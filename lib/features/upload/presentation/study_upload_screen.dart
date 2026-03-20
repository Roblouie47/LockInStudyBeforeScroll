import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_feature_config.dart';
import '../../../core/db/database_helper.dart';
import '../../../core/models/models.dart';
import '../../../core/models/quiz_type.dart';
import '../../../core/smart_quiz/smart_quiz_models.dart';
import '../../../core/widgets/modern_toast.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/services/app_share_service.dart';
import '../../../core/services/file_text_extraction_service.dart';
import '../../../core/services/note_to_quiz_service.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/services/quiz_action_ad_service.dart';
import '../../../core/services/quiz_generation_mode_service.dart';
import '../../../core/services/quiz_generator_service.dart';
import '../../../core/services/quiz_personalization_service.dart';
import '../../../core/services/sync_queue_service.dart';
import '../../quiz/presentation/quiz_unlock_screen.dart';
import 'quiz_set_editor_screen.dart';
import 'smart_quiz_preview_screen.dart';

bool hasValidQuizTitleInput(String value) {
  final text = value.trim();
  return text.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(text);
}

bool hasUsableQuizSourceText(String value) {
  return value.trim().isNotEmpty;
}

class StudyUploadScreen extends StatefulWidget {
  const StudyUploadScreen({
    super.key,
    this.guidedMode = false,
    this.onGuidedGenerateComplete,
  });

  final bool guidedMode;
  final Future<void> Function()? onGuidedGenerateComplete;

  @override
  State<StudyUploadScreen> createState() => _StudyUploadScreenState();
}

class _StudyUploadScreenState extends State<StudyUploadScreen>
    with WidgetsBindingObserver {
  static const _cardRadius = AppLayoutTokens.cardRadius;
  static const _buttonHeight = AppLayoutTokens.buttonHeight;
  static const _createStepTitle = 0;
  static const _createStepDifficulty = 1;
  static const _createStepQuizType = 2;
  static const _createStepContent = 3;
  static const _guidedStepTitle = 0;
  static const _guidedStepDifficulty = 1;
  static const _guidedStepQuizType = 2;
  static const _guidedStepContent = 3;
  static const _guidedStepGenerate = 4;
  static const _aiOnlyModeKey = 'ai_only_generation_mode';
  static const Set<String> _supportedUploadExtensions = {
    'pdf',
    'doc',
    'docx',
    'docm',
    'docs',
    'gdoc',
    'ppt',
    'pptx',
    'pptm',
    'txt',
    'text',
    'md',
    'csv',
    'json',
    'yaml',
    'yml',
    'xml',
    'html',
    'htm',
    'log',
    'rtf',
    'tsv',
    'ini',
    'cfg',
  };

  final _db = DatabaseHelper.instance;
  final _service = NoteToQuizService();
  final _previewGenerator = QuizGeneratorService();
  final _sync = SyncQueueService.instance;
  final _titleController = TextEditingController();
  final _textController = TextEditingController();

  String _difficulty = 'medium';
  bool _exactMode = false;
  Set<QuizType> _selectedQuizTypes = <QuizType>{};
  final Map<QuizType, int> _quizTypeQuestionCounts = <QuizType, int>{};
  String? _selectedFilePath;
  List<StudyFileModel> _files = const [];
  bool _isExtracting = false;
  bool _isGenerating = false;
  bool _isWeakRegenerating = false;
  bool _isActionGateBusy = false;
  bool _isPreparingPreview = false;
  String _setupStatus = 'Ready to upload and generate quiz questions.';
  QuizGenerationAvailability? _generationAvailability;
  QuizAdGateStatus? _adGateStatus;
  List<WeakTopicPerformance> _weakTopics = const [];
  bool _creatingQuizFlow = false;
  int _createQuizStep = _createStepTitle;
  int _guidedStep = _guidedStepTitle;
  bool _guidedDifficultyChosen = false;
  bool _guidedCompleted = false;
  bool _aiOnlyMode = false;
  QuizType? _focusedQuizTypeExample;
  SmartQuizPreview? _preparedPreview;
  bool _previewReviewed = false;

  bool get _isAiIntegrationLocked => !AppFeatureConfig.aiIntegrationUnlocked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _titleController.addListener(_handleTitleChanged);
    _textController.addListener(_handleNotesChanged);
    if (widget.guidedMode) {
      _selectedQuizTypes = <QuizType>{};
      _setupStatus = 'Step 1: Add a study title.';
    }
    _initializeQuizTypeDefaults();
    _loadFiles();
    _refreshGenerationEnvironment();
    _loadWeakTopics();
  }

  Future<void> _setAiOnlyMode(bool value) async {
    if (_isAiIntegrationLocked && value) {
      await _handleAiIntegrationTileTap();
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_aiOnlyModeKey, value);
    if (!mounted) {
      return;
    }
    setState(() {
      _aiOnlyMode = value;
      _preparedPreview = null;
      _previewReviewed = false;
    });
    await _refreshGenerationEnvironment();
  }

  Future<void> _handleAiIntegrationTileTap() async {
    if (_isAiIntegrationLocked) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_aiOnlyModeKey, false);
      if (mounted && _aiOnlyMode) {
        setState(() {
          _aiOnlyMode = false;
          _preparedPreview = null;
          _previewReviewed = false;
        });
      }
      await _showAiIntegrationLockedDialog();
      return;
    }

    HapticFeedback.selectionClick();
    await _setAiOnlyMode(!_aiOnlyMode);
  }

  Future<void> _showAiIntegrationLockedDialog() async {
    if (!mounted) {
      return;
    }

    final theme = Theme.of(context);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 24),
          child: Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: theme.colorScheme.outlineVariant),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        height: 52,
                        width: 52,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Icon(
                          Icons.auto_awesome_rounded,
                          color: theme.colorScheme.primary,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'AI Integration',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Unlocks at 2,000 downloads',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: theme.colorScheme.secondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    AppFeatureConfig.aiIntegrationNoticeMessage,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                  ),
                  const SizedBox(height: 18),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.share_outlined,
                          size: 18,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Share LockIn to unlock AI Integration sooner.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          child: const Text('Not Now'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () async {
                            Navigator.of(dialogContext).pop();
                            await _shareApp();
                          },
                          icon: const Icon(Icons.share_rounded, size: 18),
                          label: const Text('Share App'),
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
  }

  Future<void> _shareApp() async {
    try {
      final shared = await AppShareService.shareApp();
      if (!mounted || shared) {
        return;
      }
      ModernToast.show(
        context,
        message: 'Sharing is unavailable on this device right now.',
        type: ToastType.warning,
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ModernToast.show(
        context,
        message: 'Unable to open the share sheet right now. Please try again.',
        type: ToastType.error,
      );
    }
  }

  Future<void> _initializeQuizTypeDefaults() async {
    if (widget.guidedMode) {
      return;
    }

    final progress = await OnboardingService.getProgress();
    if (!mounted) {
      return;
    }

    final isFirstTimeUser =
        !progress.uploaded && !progress.generated && !progress.unlocked;
    setState(() {
      _selectedQuizTypes = isFirstTimeUser
          ? <QuizType>{}
          : Set<QuizType>.from(allQuizTypes());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _titleController.removeListener(_handleTitleChanged);
    _textController.removeListener(_handleNotesChanged);
    _titleController.dispose();
    _textController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshGenerationEnvironment();
    }
  }

  void _handleTitleChanged() {
    _refreshGuidedStep();
  }

  void _handleNotesChanged() {
    _invalidatePreparedPreview();
    _refreshGuidedStep();
  }

  int _countForQuizType(QuizType type) {
    final stored = _quizTypeQuestionCounts[type];
    if (stored == null || stored < 1) {
      return 10;
    }
    return stored.clamp(1, 100);
  }

  void _setCountForQuizType(QuizType type, int value) {
    final clamped = value.clamp(1, 100);
    setState(() {
      _quizTypeQuestionCounts[type] = clamped;
    });
  }

  void _refreshGuidedStep() {
    if (!widget.guidedMode || !mounted) {
      return;
    }

    final nextStatus = _guidedCompleted
        ? 'Setup done. Next, attach this quiz in Locked Apps.'
        : _guidedInstructionForStep(_guidedStep);
    if (_setupStatus != nextStatus) {
      setState(() {
        _setupStatus = nextStatus;
      });
    }
  }

  bool _hasValidTitleInput([String? value]) {
    return hasValidQuizTitleInput(value ?? _titleController.text);
  }

  bool _hasUsableSourceText([String? value]) {
    return hasUsableQuizSourceText(value ?? _textController.text);
  }

  void _handleInteractiveInputChanged({VoidCallback? onUiChanged}) {
    if (mounted && (widget.guidedMode || _creatingQuizFlow)) {
      setState(() {});
    }
    _refreshGuidedStep();
    onUiChanged?.call();
  }

  bool _isCurrentGuidedStepReady() {
    switch (_guidedStep) {
      case _guidedStepTitle:
        return _hasValidTitleInput();
      case _guidedStepDifficulty:
        return _guidedDifficultyChosen;
      case _guidedStepQuizType:
        return _selectedQuizTypes.isNotEmpty;
      case _guidedStepContent:
        return _hasUsableSourceText();
      case _guidedStepGenerate:
        return true;
      default:
        return false;
    }
  }

  void _goToNextGuidedStep() {
    if (!widget.guidedMode || !_isCurrentGuidedStepReady()) {
      return;
    }
    if (_guidedStep >= _guidedStepGenerate) {
      return;
    }

    setState(() {
      _guidedStep += 1;
      _setupStatus = _guidedInstructionForStep(_guidedStep);
    });
  }

  void _confirmDifficultySelection() {
    if (!widget.guidedMode) {
      return;
    }
    setState(() {
      _guidedDifficultyChosen = true;
      _setupStatus = 'Difficulty saved. Tap Next.';
    });
  }

  Future<void> _showGuidedCompletionNotifications() async {
    if (!mounted) {
      return;
    }

    ModernToast.show(
      context,
      message: 'Congratulations! Your quiz has already been generated.',
      type: ToastType.success,
    );

    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted) {
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Next Guided Step'),
          content: const Text(
            'Next, open Locked Apps, pick an app, choose this quiz, and save it. Then start protection from Home.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Got it'),
            ),
          ],
        );
      },
    );
  }

  String _guidedInstructionForStep(int step) {
    switch (step) {
      case _guidedStepTitle:
        return 'Step 1: Add your study title.';
      case _guidedStepDifficulty:
        return 'Step 2: Pick a difficulty.';
      case _guidedStepQuizType:
        return 'Step 3: Pick at least one quiz type.';
      case _guidedStepContent:
        return _usesOfflineExtraction
            ? 'Step 4: Upload a file or type notes for offline quiz building.'
            : 'Step 4: Upload a file or type notes.';
      case _guidedStepGenerate:
        return 'Step 5: Generate your quiz.';
      default:
        return 'Complete each guided step to continue.';
    }
  }

  String _difficultyGuidanceText() {
    switch (_difficulty) {
      case 'easy':
        return 'Easy: direct questions and simple recall.';
      case 'hard':
        return 'Hard: fewer clues and stronger distractors.';
      case 'exact':
        return 'Exact: stays close to your source wording.';
      case 'medium':
      default:
        return 'Medium: balanced recall and understanding.';
    }
  }

  void _handleDifficultySelected(
    String difficulty,
    bool exactMode, {
    VoidCallback? onUpdated,
  }) {
    if (!mounted) {
      return;
    }

    setState(() {
      _difficulty = difficulty;
      _exactMode = exactMode;
      _preparedPreview = null;
      _previewReviewed = false;
      if (widget.guidedMode) {
        _guidedDifficultyChosen = true;
      }
    });
    _refreshGuidedStep();
    onUpdated?.call();
  }

  void _toggleQuizTypeSelection(
    QuizType type,
    bool value, {
    VoidCallback? onUiChanged,
  }) {
    setState(() {
      if (value) {
        _selectedQuizTypes = {..._selectedQuizTypes, type};
        _quizTypeQuestionCounts[type] = _countForQuizType(type);
        _focusedQuizTypeExample = type;
      } else {
        final next = {..._selectedQuizTypes}..remove(type);
        _selectedQuizTypes = next;
        _quizTypeQuestionCounts.remove(type);
        if (_focusedQuizTypeExample == type) {
          _focusedQuizTypeExample = next.isEmpty ? null : next.last;
        }
      }
      _preparedPreview = null;
      _previewReviewed = false;
    });
    _refreshGuidedStep();
    onUiChanged?.call();
  }

  String _quizTypeExampleText(QuizType type) {
    switch (type) {
      case QuizType.multipleChoice:
        return 'Multiple Choice:\n"Which statement best explains spaced repetition?"\nPick one answer.';
      case QuizType.fillInTheBlanks:
        return 'Fill in the Blanks:\n"Spaced _____ improves memory."\nFill in the missing term.';
      case QuizType.matching:
        return 'Matching:\n"Match each term with its meaning."\nConnect each pair.';
      case QuizType.multipleResponse:
        return 'Multiple Response:\n"Select all elements of communication."\nChoose every correct answer.';
      case QuizType.identification:
        return 'Identification:\n"What term matches this meaning?"\nRecall the correct term.';
      case QuizType.evaluation:
        return 'Evaluation:\n"Which statement best fits the lesson?"\nChoose the best supported answer.';
      case QuizType.trueFalse:
        return 'True or False:\n"Spaced review helps memory."\nDecide if it is true.';
      case QuizType.flashcard:
        return 'Flashcard:\nFront: "Spaced repetition"\nBack: "A review method over time."\nRecall, then reveal.';
    }
  }

  String _quizTypeCoachText() {
    final type = _focusedQuizTypeExample;
    if (type == null) {
      return 'Pick a quiz type to preview it.';
    }
    return 'Nice choice. ${type.label} will look like this in LockIn.';
  }

  String _contentCoachText() {
    if (_selectedFilePath != null) {
      return _usesOfflineExtraction
          ? 'File attached. Offline mode will use the exact text.'
          : 'File attached. Review the text, then generate.';
    }
    if (_textController.text.trim().isNotEmpty) {
      return _usesOfflineExtraction
          ? 'Good. Your notes are ready for offline quiz building.'
          : 'Good. Your typed notes are ready to turn into questions.';
    }
    return _usesOfflineExtraction
        ? 'Add notes or upload a file. Offline mode reads exact text, bullets, and "Term - meaning" lines.'
        : 'Add notes or upload a file. This becomes your quiz source.';
  }

  IconData _quizTypeIcon(QuizType type) {
    switch (type) {
      case QuizType.multipleChoice:
        return Icons.rule_folder_rounded;
      case QuizType.fillInTheBlanks:
        return Icons.short_text_rounded;
      case QuizType.matching:
        return Icons.hub_rounded;
      case QuizType.multipleResponse:
        return Icons.done_all_rounded;
      case QuizType.identification:
        return Icons.psychology_alt_rounded;
      case QuizType.evaluation:
        return Icons.insights_rounded;
      case QuizType.trueFalse:
        return Icons.alt_route_rounded;
      case QuizType.flashcard:
        return Icons.style_rounded;
    }
  }

  Future<void> _loadFiles() async {
    final files = await _db.getStudyFiles();
    if (!mounted) {
      return;
    }
    setState(() => _files = files);
  }

  Future<void> _refreshGenerationEnvironment() async {
    await QuizActionAdService.primeAdIfNeeded();
    final availability = await QuizGenerationModeService.resolve();
    final adStatus = await QuizActionAdService.getStatus();
    final prefs = await SharedPreferences.getInstance();
    final storedAiOnlyMode = prefs.getBool(_aiOnlyModeKey) ?? false;
    final effectiveAiOnlyMode =
        AppFeatureConfig.aiIntegrationUnlocked && storedAiOnlyMode;
    if (!AppFeatureConfig.aiIntegrationUnlocked && storedAiOnlyMode) {
      await prefs.setBool(_aiOnlyModeKey, false);
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _generationAvailability = availability;
      _adGateStatus = adStatus;
      _aiOnlyMode = effectiveAiOnlyMode;
    });
  }

  Future<void> _loadWeakTopics() async {
    final weakTopics = await QuizPersonalizationService.getWeakTopics();
    if (!mounted) {
      return;
    }
    setState(() => _weakTopics = weakTopics);
  }

  String _aiIntegrationSubtitle() {
    if (_isAiIntegrationLocked) {
      return 'Locked until LockIn reaches 2,000 downloads. Tap to learn more and share the app.';
    }

    if (_usesOfflineExtraction) {
      return 'Available, but offline mode is active right now.';
    }

    return 'Requires a valid GPT4All local result.';
  }

  Widget _buildAiIntegrationCard(ThemeData theme) {
    final titleStyle = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
      color: theme.colorScheme.onSurface,
    );

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(_cardRadius),
        onTap: _handleAiIntegrationTileTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 44,
                width: 44,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Icon(
                  _isAiIntegrationLocked
                      ? Icons.lock_rounded
                      : Icons.auto_awesome_rounded,
                  size: 22,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('AI Integration', style: titleStyle),
                        ),
                        if (_isAiIntegrationLocked)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Locked',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.secondary,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _aiIntegrationSubtitle(),
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              IgnorePointer(
                child: Switch.adaptive(
                  value: _isAiIntegrationLocked ? false : _aiOnlyMode,
                  onChanged: (_) {},
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _deleteSourceFileQuizSet(StudyFileModel file) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Remove source quiz set?'),
          content: Text('Remove "${file.fileName}" and its quiz questions?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );

    if (confirm != true) {
      return;
    }

    try {
      await _db.deleteSourceFileQuizSet(file.fileName);
      await _loadFiles();
      await _loadWeakTopics();

      // Sync failure should not block local deletion UX.
      try {
        await _sync.enqueueChange(
          entityType: 'study_file',
          action: 'delete',
          payload: {
            'id': file.fileName,
            'file_name': file.fileName,
            'deleted_at': DateTime.now().toIso8601String(),
          },
        );
      } catch (_) {}

      if (!mounted) {
        return;
      }

      final stillExists = _files.any(
        (f) =>
            f.fileName.trim().toLowerCase() ==
            file.fileName.trim().toLowerCase(),
      );
      if (stillExists) {
        ModernToast.show(
          context,
          message: 'Could not remove ${file.fileName}. Please try again.',
          type: ToastType.error,
          duration: const Duration(milliseconds: 2800),
        );
        return;
      }

      ModernToast.show(
        context,
        message: 'Removed ${file.fileName} quiz set.',
        type: ToastType.warning,
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ModernToast.show(
        context,
        message: 'Failed to remove ${file.fileName}. Please try again.',
        type: ToastType.error,
        duration: const Duration(milliseconds: 2600),
      );
    }
  }

  Future<void> _openQuizSetManager(StudyFileModel file) async {
    bool? changed;
    try {
      changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => QuizSetEditorScreen(initialFile: file),
        ),
      );
    } catch (_) {
      if (mounted) {
        ModernToast.show(
          context,
          message:
              'Something went wrong while opening your quiz. Please try again.',
          type: ToastType.error,
          duration: const Duration(milliseconds: 2600),
        );
      }
      return;
    }

    if (changed == true) {
      await _loadFiles();
      if (!mounted) {
        return;
      }
      ModernToast.show(
        context,
        message: 'Quiz set updated.',
        type: ToastType.success,
      );
      return;
    }

    await _loadFiles();
  }

  bool get _usesOfflineExtraction =>
      _generationAvailability?.usesOfflineExtraction ?? true;

  String get _modeStatusLabel =>
      _generationAvailability?.statusLabel ?? 'Checking generation mode';

  String get _modeStatusMessage =>
      _generationAvailability?.statusMessage ?? 'Checking the best quiz mode.';

  void _invalidatePreparedPreview() {
    if (_preparedPreview == null && !_previewReviewed) {
      return;
    }
    if (!mounted) {
      _preparedPreview = null;
      _previewReviewed = false;
      return;
    }
    setState(() {
      _preparedPreview = null;
      _previewReviewed = false;
    });
  }

  Future<bool> _ensurePreviewReviewed() async {
    if (_isPreparingPreview) {
      return false;
    }

    final title = _titleController.text.trim();
    final text = _textController.text.trim();
    if (!_hasValidTitleInput(title) || !_hasUsableSourceText(text)) {
      ModernToast.show(
        context,
        message:
            'Add a valid title and usable source text before reviewing the quiz structure.',
        type: ToastType.warning,
      );
      return false;
    }
    if (_selectedQuizTypes.isEmpty) {
      ModernToast.show(
        context,
        message: 'Select at least one quiz type before opening the preview.',
        type: ToastType.warning,
      );
      return false;
    }

    if (_preparedPreview != null && _previewReviewed) {
      return true;
    }

    try {
      setState(() {
        _isPreparingPreview = true;
        _setupStatus = 'Analyzing your source...';
      });

      final preview = await _previewGenerator.buildPreview(
        noteText: text,
        targetCount: _selectedQuizTypes.fold<int>(
          0,
          (sum, type) => sum + _countForQuizType(type),
        ),
        quizTypes: _selectedQuizTypes,
        difficulty: _exactMode ? 'exact' : _difficulty,
        preserveSourceWording: true,
        forceRefresh: false,
      );

      if (!mounted) {
        return false;
      }

      final reviewed = await Navigator.of(context).push<SmartQuizPreview>(
        MaterialPageRoute(
          builder: (_) => SmartQuizPreviewScreen(
            initialPreview: preview,
            difficulty: _exactMode ? 'exact' : _difficulty,
            quizTypes: _selectedQuizTypes,
            usesOfflineExtraction: _usesOfflineExtraction,
            modeLabel: _modeStatusLabel,
          ),
        ),
      );

      if (!mounted || reviewed == null) {
        setState(() {
          _setupStatus = 'Preview canceled. Review the structure first.';
        });
        return false;
      }

      setState(() {
        _preparedPreview = reviewed;
        _previewReviewed = true;
        _setupStatus = 'Preview confirmed. Ready to generate.';
      });
      return true;
    } catch (_) {
      if (!mounted) {
        return false;
      }
      setState(() {
        _setupStatus = 'Preview failed. Check the source text and try again.';
      });
      ModernToast.show(
        context,
        message: 'Could not build a reliable preview from this source text.',
        type: ToastType.error,
      );
      return false;
    } finally {
      if (mounted) {
        setState(() => _isPreparingPreview = false);
      }
    }
  }

  String _buildExtractionHintMessage(String fileNameOrPath) {
    final fileName = _extractFileName(fileNameOrPath) ?? fileNameOrPath;
    final ext = _extractExtension(fileName).toLowerCase();
    if (ext == 'pdf') {
      return 'Could not read text from $fileName. If it is image-only, run OCR first.';
    }
    if (ext == 'doc' || ext == 'docx' || ext == 'docm' || ext == 'gdoc') {
      return 'Could not read text from $fileName. Save it again as .docx and retry.';
    }
    if (ext == 'ppt' || ext == 'pptx' || ext == 'pptm') {
      return 'Could not read text from $fileName. Make sure the slide text is editable.';
    }
    if (_supportedUploadExtensions.contains(ext)) {
      return 'Could not read text from $fileName. Save it as UTF-8 text and retry.';
    }
    return 'Could not read text from $fileName. Try another copy or export it as .docx or .pdf.';
  }

  Future<bool> _requireQuizActionAccess(QuizAdAction action) async {
    if (_isActionGateBusy) {
      return false;
    }

    setState(() {
      _isActionGateBusy = true;
      _setupStatus = action.statusMessage;
    });

    try {
      final result = await QuizActionAdService.requireAccess(
        context,
        action: action,
      );
      await _refreshGenerationEnvironment();
      if (!mounted) {
        return result.granted;
      }
      setState(() => _setupStatus = result.message);
      if (!result.granted) {
        ModernToast.show(
          context,
          message: result.message,
          type: ToastType.warning,
          duration: const Duration(milliseconds: 2600),
        );
      } else if (result.usedFallback) {
        ModernToast.show(
          context,
          message: result.message,
          type: ToastType.info,
          duration: const Duration(milliseconds: 2600),
        );
      }
      return result.granted;
    } finally {
      if (mounted) {
        setState(() => _isActionGateBusy = false);
      }
    }
  }

  Widget _buildGenerationModeCard(ThemeData theme) {
    final colorScheme = theme.colorScheme;
    final usesOffline = _usesOfflineExtraction;
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
        side: BorderSide(
          color: usesOffline
              ? colorScheme.tertiary.withValues(alpha: 0.35)
              : colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: usesOffline
                        ? colorScheme.tertiaryContainer
                        : colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    usesOffline
                        ? Icons.offline_bolt_rounded
                        : Icons.auto_awesome_rounded,
                    color: usesOffline
                        ? colorScheme.onTertiaryContainer
                        : colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _modeStatusLabel,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _modeStatusMessage,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (usesOffline) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: const [
                  _ModeHintChip(label: 'Exact text kept'),
                  _ModeHintChip(label: 'Bullets read'),
                  _ModeHintChip(label: 'Term - meaning parsed'),
                  _ModeHintChip(label: 'No fake paraphrasing'),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAdRequirementCard(
    ThemeData theme, {
    required QuizAdAction action,
  }) {
    final colorScheme = theme.colorScheme;
    final adStatus = _adGateStatus;
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.ondemand_video_rounded,
                    color: colorScheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${action.label} ad requirement',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        action.helperMessage,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (adStatus != null) ...[
              const SizedBox(height: 10),
              Text(
                '${adStatus.statusLabel}: ${adStatus.statusMessage}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPreviewCard(ThemeData theme) {
    final preview = _preparedPreview;
    final colorScheme = theme.colorScheme;
    final enabledCount = preview?.enabledItems.length ?? 0;
    final termCount = preview == null
        ? 0
        : (preview.typeCounts['term_definition'] ?? 0) +
              (preview.typeCounts['bullet_term_definition'] ?? 0);
    final factCount = preview?.typeCounts['factual_statement'] ?? 0;
    final groupCount =
        preview?.groups.where((group) => group.isConfirmed).length ?? 0;

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
        side: BorderSide(
          color: _previewReviewed
              ? colorScheme.primary.withValues(alpha: 0.24)
              : colorScheme.outlineVariant,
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
                    color: _previewReviewed
                        ? colorScheme.primaryContainer
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    _previewReviewed
                        ? Icons.fact_check_rounded
                        : Icons.preview_rounded,
                    color: _previewReviewed
                        ? colorScheme.onPrimaryContainer
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _previewReviewed
                            ? 'Smart preview confirmed'
                            : 'Smart preview required',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _previewReviewed
                            ? 'Your preview is ready. Reopen it anytime to fix terms or groups.'
                            : 'Review terms, facts, and groups before final generation.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (preview != null) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _ModeHintChip(label: 'Enabled: $enabledCount'),
                  _ModeHintChip(label: 'Terms: $termCount'),
                  _ModeHintChip(label: 'Facts: $factCount'),
                  _ModeHintChip(label: 'Groups: $groupCount'),
                  _ModeHintChip(
                    label: 'Estimate: ${preview.estimatedQuestionCount}',
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _isPreparingPreview ? null : _ensurePreviewReviewed,
                icon: Icon(
                  _previewReviewed
                      ? Icons.edit_note_rounded
                      : Icons.remove_red_eye_outlined,
                ),
                label: Text(
                  _previewReviewed
                      ? 'Review structure again'
                      : 'Review structure',
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, _buttonHeight),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _generateButtonLabel() {
    if (_isGenerating) {
      return 'Generating...';
    }
    if (_isPreparingPreview) {
      return 'Preparing preview...';
    }
    if (_isActionGateBusy) {
      return 'Preparing ad...';
    }
    return 'Watch ad to generate';
  }

  Future<void> _pickFile() async {
    setState(() {
      _isExtracting = true;
      _setupStatus = 'Selecting file...';
    });

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
      );

      final file = result?.files.single;
      if (file == null) {
        if (mounted) {
          setState(() {
            _isExtracting = false;
            _setupStatus = 'Upload skipped. Select a study file to continue.';
          });
          _refreshGuidedStep();
        }
        return;
      }

      final extension = _inferUploadExtension(file);
      if (extension.isNotEmpty &&
          !_supportedUploadExtensions.contains(extension)) {
        if (!mounted) {
          return;
        }
        setState(() {
          _isExtracting = false;
          _setupStatus =
              'Unsupported file. Use PDF, Word, PowerPoint, TXT, or Markdown.';
        });
        ModernToast.show(
          context,
          message:
              'Unsupported file type: .${extension.isEmpty ? 'unknown' : extension}.',
          type: ToastType.warning,
          duration: const Duration(milliseconds: 2400),
        );
        return;
      }

      final filePath = await _resolvePickedFilePath(
        file,
        preferredExtension: extension,
      );
      if (filePath == null) {
        if (!mounted) {
          return;
        }
        setState(() {
          _isExtracting = false;
          _setupStatus = 'Upload failed. Please choose the file again.';
        });
        ModernToast.show(
          context,
          message: 'Could not read the selected file. Please choose it again.',
          type: ToastType.error,
          duration: const Duration(milliseconds: 2600),
        );
        return;
      }

      final fileNameHint = _buildFileNameHint(file.name, extension);

      if (mounted) {
        setState(() => _setupStatus = 'Extracting readable text from file...');
      }

      final extracted = await FileTextExtractionService.extractTextFromFile(
        filePath,
        fileNameHint: fileNameHint,
      );
      if (!mounted) {
        return;
      }

      if (extracted.trim().isEmpty) {
        final hintMessage = _buildExtractionHintMessage(fileNameHint);
        setState(() {
          _selectedFilePath = filePath;
          _titleController.text = fileNameHint;
          _textController.clear();
          _isExtracting = false;
          _preparedPreview = null;
          _previewReviewed = false;
          _setupStatus = hintMessage;
        });
        _refreshGuidedStep();
        ModernToast.show(
          context,
          message: hintMessage,
          type: ToastType.info,
          duration: const Duration(milliseconds: 2400),
        );
        await OnboardingService.markUploaded();
        return;
      }

      setState(() {
        _selectedFilePath = filePath;
        _titleController.text = fileNameHint;
        _textController.text = extracted;
        _isExtracting = false;
        _preparedPreview = null;
        _previewReviewed = false;
        _setupStatus = _usesOfflineExtraction
            ? 'File ready. Offline mode will use the exact text.'
            : 'File ready. Generate quiz questions to continue.';
      });
      ModernToast.show(
        context,
        message: 'File extracted successfully. Content is ready to use.',
        type: ToastType.success,
        duration: const Duration(milliseconds: 2200),
      );
      _refreshGuidedStep();
      await OnboardingService.markUploaded();
    } on PlatformException catch (e) {
      if (!mounted) {
        return;
      }
      final message = (e.message != null && e.message!.trim().isNotEmpty)
          ? e.message!
          : 'Could not read that file. Try a different file format.';
      setState(() {
        _isExtracting = false;
        _setupStatus = 'Upload failed. Try a different file or paste notes.';
      });
      ModernToast.show(
        context,
        message: message,
        type: ToastType.error,
        duration: const Duration(milliseconds: 2400),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isExtracting = false;
        _setupStatus = 'Upload failed. Try a different file or paste notes.';
      });
      ModernToast.show(
        context,
        message: 'Upload failed unexpectedly. Please try again.',
        type: ToastType.error,
        duration: const Duration(milliseconds: 2400),
      );
    }
  }

  Future<bool> _generate({bool guidedStep = false}) async {
    final previewReady = await _ensurePreviewReviewed();
    if (!previewReady) {
      return false;
    }

    final accessGranted = await _requireQuizActionAccess(
      QuizAdAction.generateQuiz,
    );
    if (!accessGranted) {
      return false;
    }

    await _refreshGenerationEnvironment();

    final title = _titleController.text.trim();
    final text = _textController.text;
    if (!_hasValidTitleInput(title) || !_hasUsableSourceText(text)) {
      if (mounted) {
        ModernToast.show(
          context,
          message: 'Add a valid title and usable source text first.',
          type: ToastType.warning,
        );
      }
      return false;
    }
    if (_selectedQuizTypes.isEmpty) {
      if (mounted) {
        ModernToast.show(
          context,
          message: 'Select at least one quiz type.',
          type: ToastType.warning,
        );
      }
      return false;
    }

    try {
      setState(() {
        _isGenerating = true;
        _setupStatus = _usesOfflineExtraction
            ? 'Generating questions from exact text...'
            : 'Generating quiz questions...';
      });
      ModernToast.show(
        context,
        message: _usesOfflineExtraction
            ? 'Offline mode is building questions from your exact text.'
            : 'Generating quiz questions...',
        type: ToastType.info,
      );
      final result = await _service.createQuestionsAndSaveWithConfig(
        config: QuizGenerationConfig(
          title: title,
          rawNoteText: text,
          filePath: _selectedFilePath,
          difficulty: _difficulty,
          exactMode: _exactMode,
          aiOnlyMode: _aiOnlyMode,
          quizTypes: _selectedQuizTypes,
          questionCountByType: {
            for (final type in _selectedQuizTypes)
              type: _countForQuizType(type),
          },
          preparedPreview: _preparedPreview,
        ),
      );

      if (!mounted) {
        return false;
      }

      ModernToast.show(
        context,
        message: 'Generated ${result.questionCount} questions.',
        type: ToastType.success,
      );
      await OnboardingService.markGenerated();
      await _sync.enqueueChange(
        entityType: 'quiz_generation',
        action: 'create',
        payload: {
          'id': '${result.noteId}_${DateTime.now().millisecondsSinceEpoch}',
          'note_id': result.noteId,
          'question_count': result.questionCount,
          'difficulty': _difficulty,
          'quiz_types': _selectedQuizTypes.map((e) => e.id).toList(),
          'quiz_type_question_counts': {
            for (final type in _selectedQuizTypes)
              type.id: _countForQuizType(type),
          },
          'generation_mode': result.execution.mode.name,
          'generation_status_label': result.execution.statusLabel,
          'device_online': result.execution.deviceOnline,
          'ai_available': result.execution.aiAvailable,
          'source_file': _extractFileName(_selectedFilePath),
          'relevance_score': result.reportCard.relevanceScore,
          'coverage_percent': result.reportCard.coveragePercent,
          'coverage_score': result.reportCard.coverageScore,
          'duplicate_removed_percent':
              result.reportCard.duplicateRemovedPercent,
          'rejected_count_off_topic': result.reportCard.rejectedCountOffTopic,
          'rejected_count_duplicate_same_type':
              result.reportCard.rejectedCountDuplicateSameType,
          'accepted_count': result.reportCard.acceptedCount,
          'preview_fingerprint': result.preview.fingerprint,
          'preview_estimated_question_count':
              result.preview.estimatedQuestionCount,
          'preview_average_confidence': result.preview.averageConfidence,
          'preview_enabled_item_count': result.preview.enabledItems.length,
          'preview_group_count': result.preview.groups.length,
          'created_at': DateTime.now().toIso8601String(),
        },
      );
      setState(() {
        _setupStatus = result.execution.usesOfflineExtraction
            ? 'Offline quiz generated from the reviewed structure.'
            : 'Quiz generated. Start a quiz set to continue.';
        _preparedPreview = null;
        _previewReviewed = false;
      });
      _selectedFilePath = null;
      _titleController.clear();
      _textController.clear();
      await _loadFiles();
      await _loadWeakTopics();

      await _showGenerationReportCard(result);

      if (guidedStep && widget.onGuidedGenerateComplete != null) {
        await widget.onGuidedGenerateComplete!();
      }

      if (guidedStep) {
        setState(() {
          _guidedCompleted = true;
        });
        await _showGuidedCompletionNotifications();
      }
      return true;
    } on StateError catch (e) {
      if (!mounted) {
        return false;
      }
      setState(() => _setupStatus = e.message);
      ModernToast.show(
        context,
        message: e.message,
        type: ToastType.error,
        duration: const Duration(milliseconds: 2400),
      );
    } catch (_) {
      if (!mounted) {
        return false;
      }
      setState(
        () => _setupStatus =
            'Generation failed. Check the content and try again.',
      );
      ModernToast.show(
        context,
        message: 'Generation failed. Check file content and try again.',
        type: ToastType.error,
        duration: const Duration(milliseconds: 2400),
      );
    } finally {
      if (mounted) {
        setState(() => _isGenerating = false);
      }
    }
    return false;
  }

  Future<void> _showGenerationReportCard(NoteToQuizResult result) async {
    if (!mounted) {
      return;
    }

    String pct(double value) => '${value.toStringAsFixed(1)}%';

    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Quiz Generation Report'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Final questions: ${result.reportCard.finalQuestionCount}',
                          ),
                          Text(
                            'Accepted count: ${result.reportCard.acceptedCount}',
                          ),
                          Text(
                            'Relevance score: ${pct(result.reportCard.relevanceScore * 100)}',
                          ),
                          Text(
                            'Topic coverage: ${pct(result.reportCard.coveragePercent)}',
                          ),
                          Text(
                            'Coverage score: ${result.reportCard.coverageScore.toStringAsFixed(2)}',
                          ),
                          Text(
                            'Duplicates removed: ${pct(result.reportCard.duplicateRemovedPercent)}',
                          ),
                          Text(
                            'Rejected off-topic: ${result.reportCard.rejectedCountOffTopic}',
                          ),
                          Text(
                            'Rejected duplicate (same type): ${result.reportCard.rejectedCountDuplicateSameType}',
                          ),
                          const SizedBox(height: 10),
                          Text(
                            result.execution.statusLabel,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(result.execution.statusMessage),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Smart preview summary',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Enabled parsed items: ${result.preview.enabledItems.length}',
                          ),
                          Text(
                            'Detected groups: ${result.preview.groups.length}',
                          ),
                          Text(
                            'Estimated questions: ${result.preview.estimatedQuestionCount}',
                          ),
                          Text(
                            'Average confidence: ${pct(result.preview.averageConfidence * 100)}',
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    result.execution.usesOfflineExtraction
                        ? 'Offline mode used exact text and local templates only.'
                        : 'AI assist was available. Local checks still applied.',
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Per-question source evidence',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  if (result.evidence.isEmpty)
                    const Text('No source evidence snippets were available.'),
                  ...result.evidence
                      .take(10)
                      .map(
                        (e) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  e.question,
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Correct answer: ${e.correctAnswer}',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  e.evidenceSnippet,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  e.sourceLink,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(fontStyle: FontStyle.italic),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Continue'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _regenerateWeakTopicsOnly() async {
    final accessGranted = await _requireQuizActionAccess(
      QuizAdAction.generateQuiz,
    );
    if (!accessGranted) {
      return;
    }

    if (_weakTopics.isEmpty) {
      if (mounted) {
        ModernToast.show(
          context,
          message: 'No weak topics yet. Complete more quiz attempts first.',
          type: ToastType.info,
        );
      }
      return;
    }

    var content = _textController.text.trim();
    if (content.isEmpty && _selectedFilePath != null) {
      content = (await FileTextExtractionService.extractTextFromFile(
        _selectedFilePath!,
      )).trim();
    }
    if (content.isEmpty) {
      if (mounted) {
        ModernToast.show(
          context,
          message: 'Add source notes or select a file first.',
          type: ToastType.warning,
        );
      }
      return;
    }

    setState(() {
      _isWeakRegenerating = true;
      _setupStatus = 'Regenerating weak-topic-only questions...';
    });

    try {
      final difficulty =
          await QuizPersonalizationService.suggestDifficultyForWeakAreas(
            _exactMode ? 'exact' : _difficulty,
          );
      final noteId = await _db.insertNote(
        NoteModel(
          title: (_titleController.text.trim().isEmpty
              ? 'Weak Topic Regeneration'
              : _titleController.text.trim()),
          content: content,
          sourceType: _selectedFilePath == null ? 'manual' : 'file',
          createdAt: DateTime.now(),
        ),
      );

      final regenerated =
          await QuizPersonalizationService.generateWeakTopicQuestions(
            noteId: noteId,
            noteText: content,
            difficulty: difficulty,
            quizTypes: _selectedQuizTypes,
            targetCount: 10,
            sourceFile: _extractFileName(_selectedFilePath),
          );

      if (regenerated.isEmpty) {
        if (mounted) {
          setState(
            () => _setupStatus =
                'No weak-topic questions could be generated from current notes.',
          );
          ModernToast.show(
            context,
            message: 'No weak-topic questions generated. Try richer notes.',
            type: ToastType.warning,
          );
        }
        return;
      }

      await _db.insertQuestions(regenerated);
      await _sync.enqueueChange(
        entityType: 'quiz_generation',
        action: 'create',
        payload: {
          'id': '${noteId}_${DateTime.now().millisecondsSinceEpoch}',
          'note_id': noteId,
          'question_count': regenerated.length,
          'difficulty': difficulty,
          'mode': 'weak_topic_regeneration',
          'quiz_types': _selectedQuizTypes.map((e) => e.id).toList(),
          'source_file': _extractFileName(_selectedFilePath),
          'created_at': DateTime.now().toIso8601String(),
        },
      );

      if (mounted) {
        setState(
          () => _setupStatus =
              'Weak-topic-only questions regenerated successfully.',
        );
        ModernToast.show(
          context,
          message: 'Generated ${regenerated.length} weak-topic questions.',
          type: ToastType.success,
        );
      }
      await _loadFiles();
      await _loadWeakTopics();
    } catch (_) {
      if (mounted) {
        setState(() => _setupStatus = 'Weak-topic regeneration failed.');
        ModernToast.show(
          context,
          message: 'Weak-topic regeneration failed. Please try again.',
          type: ToastType.error,
          duration: const Duration(milliseconds: 2400),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isWeakRegenerating = false);
      }
    }
  }

  void _closeCreateQuizFlow() {
    setState(() {
      _creatingQuizFlow = false;
      _createQuizStep = _createStepTitle;
      _setupStatus = _usesOfflineExtraction
          ? 'Ready to extract content and build quiz questions offline.'
          : 'Ready to upload and generate quiz questions.';
    });
  }

  bool _isCurrentCreateStepReady() {
    switch (_createQuizStep) {
      case _createStepTitle:
        return _hasValidTitleInput();
      case _createStepDifficulty:
        return true;
      case _createStepQuizType:
        return _selectedQuizTypes.isNotEmpty;
      case _createStepContent:
        return _hasValidTitleInput() && _hasUsableSourceText();
      default:
        return false;
    }
  }

  Future<bool> _nextCreateQuizStep() async {
    if (!_isCurrentCreateStepReady()) {
      return false;
    }

    if (_createQuizStep < _createStepContent) {
      setState(() {
        _createQuizStep += 1;
        if (_createQuizStep == _createStepDifficulty) {
          _setupStatus = 'Step 2: Choose difficulty.';
        } else if (_createQuizStep == _createStepQuizType) {
          _setupStatus = 'Step 3: Select one or more quiz types.';
        } else if (_createQuizStep == _createStepContent) {
          _setupStatus = _usesOfflineExtraction
              ? 'Step 4: Extract content, review exact lines, then generate the offline quiz.'
              : 'Step 4: Upload/extract content, then generate quiz.';
        }
      });
      return false;
    }

    final generated = await _generate(
      guidedStep: widget.guidedMode && !_guidedCompleted,
    );
    if (!mounted || !generated) {
      return false;
    }

    setState(() {
      _creatingQuizFlow = false;
      _createQuizStep = _createStepTitle;
    });
    return true;
  }

  void _previousCreateQuizStep() {
    if (_createQuizStep == _createStepTitle) {
      _closeCreateQuizFlow();
      return;
    }
    setState(() {
      _createQuizStep -= 1;
    });
  }

  Future<void> _handleCreateQuizPressed() async {
    final accessGranted = await _requireQuizActionAccess(
      QuizAdAction.createQuiz,
    );
    if (!accessGranted || !mounted) {
      return;
    }
    await _openCreateQuizWizardPage();
  }

  Future<void> _openCreateQuizWizardPage() async {
    if (!mounted) {
      return;
    }

    final previousSelectedQuizTypes = Set<QuizType>.from(_selectedQuizTypes);
    final previousQuizTypeQuestionCounts = Map<QuizType, int>.from(
      _quizTypeQuestionCounts,
    );
    final previousFocusedQuizTypeExample = _focusedQuizTypeExample;
    var generatedQuiz = false;

    setState(() {
      _selectedQuizTypes = <QuizType>{};
      _quizTypeQuestionCounts.clear();
      _focusedQuizTypeExample = null;
      _createQuizStep = _createStepTitle;
      _setupStatus = 'Step 1: Enter your quiz title.';
    });

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (wizardContext) {
          return StatefulBuilder(
            builder: (wizardContext, setWizardState) {
              final theme = Theme.of(wizardContext);
              final media = MediaQuery.of(wizardContext);
              final editorHeight = media.size.height < 760 ? 170.0 : 220.0;
              final isFinalStep = _createQuizStep == _createStepContent;
              final stepLabel = _createQuizStep == _createStepTitle
                  ? 'Step 1 of 4: Title'
                  : _createQuizStep == _createStepDifficulty
                  ? 'Step 2 of 4: Difficulty'
                  : _createQuizStep == _createStepQuizType
                  ? 'Step 3 of 4: Quiz Type'
                  : (_usesOfflineExtraction
                        ? 'Step 4 of 4: Extract and Build'
                        : 'Step 4 of 4: Extract and Generate');

              Future<void> goNext() async {
                final shouldClose = await _nextCreateQuizStep();
                if (!wizardContext.mounted) {
                  return;
                }
                if (shouldClose) {
                  generatedQuiz = true;
                  Navigator.of(wizardContext).pop();
                  return;
                }
                setWizardState(() {});
              }

              void goBack() {
                if (_createQuizStep == _createStepTitle) {
                  Navigator.of(wizardContext).pop();
                  return;
                }
                _previousCreateQuizStep();
                setWizardState(() {});
              }

              return Scaffold(
                appBar: AppBar(title: const Text('Create a Quiz')),
                body: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Card(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(_cardRadius),
                          ),
                          color: theme.colorScheme.primaryContainer,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  stepLabel,
                                  style: theme.textTheme.titleMedium,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _setupStatus,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: SingleChildScrollView(
                            child: _buildCreateQuizStepContent(
                              theme,
                              editorHeight,
                              onUiChanged: () {
                                if (wizardContext.mounted) {
                                  setWizardState(() {});
                                }
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed:
                                    (_isExtracting ||
                                        _isGenerating ||
                                        _isActionGateBusy)
                                    ? null
                                    : goBack,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, _buttonHeight),
                                ),
                                child: Text(
                                  _createQuizStep == _createStepTitle
                                      ? 'Back'
                                      : 'Previous',
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed:
                                    (_isExtracting ||
                                        _isGenerating ||
                                        _isActionGateBusy ||
                                        !_isCurrentCreateStepReady())
                                    ? null
                                    : goNext,
                                icon: Icon(
                                  isFinalStep
                                      ? Icons.auto_awesome_rounded
                                      : Icons.arrow_forward_rounded,
                                ),
                                label: Text(
                                  isFinalStep ? _generateButtonLabel() : 'Next',
                                ),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, _buttonHeight),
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
      ),
    );

    if (!generatedQuiz && mounted) {
      setState(() {
        _selectedQuizTypes = previousSelectedQuizTypes;
        _quizTypeQuestionCounts
          ..clear()
          ..addAll(previousQuizTypeQuestionCounts);
        _focusedQuizTypeExample = previousFocusedQuizTypeExample;
      });
    }
  }

  Widget _buildSourceFileQuizSetsList(ThemeData theme, double listHeight) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Source file quiz sets', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        SizedBox(
          height: listHeight,
          child: _files.isEmpty
              ? const Center(child: Text('No uploaded files yet.'))
              : ListView.builder(
                  itemCount: _files.length,
                  itemBuilder: (context, index) {
                    final file = _files[index];
                    return Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(_cardRadius),
                      ),
                      child: ListTile(
                        onTap: () => _openQuizSetManager(file),
                        title: Text(file.fileName),
                        subtitle: Text('Type: ${file.fileType}'),
                        trailing: Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            IconButton(
                              tooltip: 'Manage quiz set',
                              onPressed: () => _openQuizSetManager(file),
                              icon: const Icon(Icons.tune_rounded),
                            ),
                            IconButton(
                              tooltip: 'Remove source quiz set',
                              onPressed: () => _deleteSourceFileQuizSet(file),
                              icon: const Icon(Icons.delete_outline_rounded),
                            ),
                            FilledButton.tonal(
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => QuizUnlockScreen(
                                      packageName: 'manual.practice.session',
                                      requiredCorrectAnswers: 3,
                                      initialDifficulty: _difficulty,
                                      initialSourceFile: file.fileName,
                                      initialQuizTypeIds: _selectedQuizTypes
                                          .map((e) => e.id)
                                          .toList(),
                                    ),
                                  ),
                                );
                              },
                              child: const Text('Start Quiz'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, _buttonHeight),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildQuizTypeSelectionContent(
    ThemeData theme, {
    required bool guidedExperience,
    VoidCallback? onUiChanged,
  }) {
    final previewType =
        _focusedQuizTypeExample ??
        (_selectedQuizTypes.isEmpty ? null : _selectedQuizTypes.last);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (guidedExperience)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _GuideCoachCard(
              accentColor: theme.colorScheme.primary,
              title: 'Step 3 coach',
              message: _quizTypeCoachText(),
            ),
          ),
        Text('Quiz types (single or mixed)', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: studyQuizTypes().map((type) {
            final selected = _selectedQuizTypes.contains(type);
            return _QuizTypeOptionTile(
              label: type.label,
              icon: _quizTypeIcon(type),
              selected: selected,
              guided: guidedExperience,
              onTap: () => _toggleQuizTypeSelection(
                type,
                !selected,
                onUiChanged: onUiChanged,
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: previewType == null
              ? _QuizTypeExampleCard(
                  key: const ValueKey<String>('quiz-type-preview-empty'),
                  title: 'Choose a format',
                  subtitle: 'Select a quiz type to preview the unlock view.',
                  icon: Icons.tips_and_updates_rounded,
                  accentColor: theme.colorScheme.primary,
                )
              : _QuizTypeExampleCard(
                  key: ValueKey<String>(previewType.id),
                  title: previewType.label,
                  subtitle: _quizTypeExampleText(previewType),
                  icon: _quizTypeIcon(previewType),
                  accentColor: theme.colorScheme.primary,
                ),
        ),
        if (_selectedQuizTypes.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Questions per quiz type (max 100 each)',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Column(
            children: _selectedQuizTypes.toList(growable: false).map((type) {
              final current = _countForQuizType(type);
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  margin: EdgeInsets.zero,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_cardRadius),
                    side: BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            type.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Decrease',
                          onPressed: current > 1
                              ? () {
                                  _setCountForQuizType(type, current - 1);
                                  onUiChanged?.call();
                                }
                              : null,
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                        ),
                        SizedBox(
                          width: 46,
                          child: Text(
                            '$current',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Increase',
                          onPressed: current < 100
                              ? () {
                                  _setCountForQuizType(type, current + 1);
                                  onUiChanged?.call();
                                }
                              : null,
                          icon: const Icon(Icons.add_circle_outline_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildContentComposer(
    ThemeData theme,
    double editorHeight, {
    required bool guidedExperience,
    VoidCallback? onUiChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (guidedExperience)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _GuideCoachCard(
              accentColor: theme.colorScheme.tertiary,
              title: 'Step 4 coach',
              message: _contentCoachText(),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _GuideBadge(
              icon: Icons.edit_note_rounded,
              label: 'Type notes',
              selected: _textController.text.trim().isNotEmpty,
              color: theme.colorScheme.primary,
            ),
            _GuideBadge(
              icon: Icons.upload_file_rounded,
              label: 'Upload file',
              selected: _selectedFilePath != null,
              color: theme.colorScheme.tertiary,
            ),
          ],
        ),
        const SizedBox(height: 10),
        _buildGenerationModeCard(theme),
        const SizedBox(height: 10),
        _buildPreviewCard(theme),
        const SizedBox(height: 10),
        Text(
          _usesOfflineExtraction
              ? 'Upload a file or type notes. Offline mode reads exact lines, bullets, and definition patterns.'
              : 'Upload a file or type notes.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: editorHeight,
          child: TextField(
            controller: _textController,
            onChanged: (_) =>
                _handleInteractiveInputChanged(onUiChanged: onUiChanged),
            maxLines: null,
            expands: true,
            decoration: InputDecoration(
              labelText: _usesOfflineExtraction
                  ? 'Exact extracted text for offline quiz building'
                  : 'Extracted text or plain notes',
              border: const OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _buildAdRequirementCard(theme, action: QuizAdAction.generateQuiz),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _isExtracting || _isGenerating || _isActionGateBusy
                ? null
                : _pickFile,
            icon: const Icon(Icons.upload_file_rounded),
            label: Text(
              _selectedFilePath == null ? 'Upload file' : 'Replace file',
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, _buttonHeight),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCreateQuizStepContent(
    ThemeData theme,
    double editorHeight, {
    VoidCallback? onUiChanged,
  }) {
    if (_createQuizStep == _createStepTitle) {
      return TextField(
        controller: _titleController,
        onChanged: (_) =>
            _handleInteractiveInputChanged(onUiChanged: onUiChanged),
        decoration: const InputDecoration(
          labelText: 'Study file title',
          border: OutlineInputBorder(),
        ),
      );
    }

    if (_createQuizStep == _createStepDifficulty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Difficulty', style: theme.textTheme.labelLarge),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _DifficultyChip(
                label: 'Easy',
                selected: _difficulty == 'easy' && !_exactMode,
                onTap: () => _handleDifficultySelected(
                  'easy',
                  false,
                  onUpdated: onUiChanged,
                ),
              ),
              _DifficultyChip(
                label: 'Medium',
                selected: _difficulty == 'medium' && !_exactMode,
                onTap: () => _handleDifficultySelected(
                  'medium',
                  false,
                  onUpdated: onUiChanged,
                ),
              ),
              _DifficultyChip(
                label: 'Hard',
                selected: _difficulty == 'hard' && !_exactMode,
                onTap: () => _handleDifficultySelected(
                  'hard',
                  false,
                  onUpdated: onUiChanged,
                ),
              ),
              _DifficultyChip(
                label: 'Exact',
                selected: _exactMode,
                onTap: () => _handleDifficultySelected(
                  'exact',
                  true,
                  onUpdated: onUiChanged,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(_difficultyGuidanceText(), style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          _buildAiIntegrationCard(theme),
        ],
      );
    }

    if (_createQuizStep == _createStepQuizType) {
      return _buildQuizTypeSelectionContent(
        theme,
        guidedExperience: widget.guidedMode,
        onUiChanged: onUiChanged,
      );
    }

    return _buildContentComposer(
      theme,
      editorHeight,
      guidedExperience: widget.guidedMode,
      onUiChanged: onUiChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (widget.guidedMode) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final listHeight = constraints.maxHeight < 760 ? 200.0 : 260.0;
              return SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(_cardRadius),
                      ),
                      color: theme.colorScheme.primaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Quick setup',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Tap Watch Ad to Create Quiz to start: Title -> Difficulty -> Quiz Type -> Content.',
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(_cardRadius),
                      ),
                      color: theme.colorScheme.surfaceContainerHighest,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            if (_isExtracting || _isGenerating)
                              const SizedBox(
                                height: 16,
                                width: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                ),
                              )
                            else
                              const Icon(Icons.check_circle_outline_rounded),
                            const SizedBox(width: 10),
                            Expanded(child: Text(_setupStatus)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _buildAdRequirementCard(
                      theme,
                      action: QuizAdAction.createQuiz,
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed:
                            (_isExtracting ||
                                _isGenerating ||
                                _isActionGateBusy)
                            ? null
                            : _handleCreateQuizPressed,
                        icon: const Icon(Icons.add_circle_outline_rounded),
                        label: const Text('Watch Ad to Create Quiz'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, _buttonHeight),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildSourceFileQuizSetsList(theme, listHeight),
                    const SizedBox(height: 10),
                    Text(
                      'After your first quiz, attach it in Locked Apps.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
    }

    if (!widget.guidedMode) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compactHeight = constraints.maxHeight < 760;
              final editorHeight = compactHeight ? 180.0 : 240.0;
              final listHeight = compactHeight ? 200.0 : 260.0;

              if (_creatingQuizFlow) {
                final stepLabel = _createQuizStep == _createStepTitle
                    ? 'Step 1 of 4: Title'
                    : _createQuizStep == _createStepDifficulty
                    ? 'Step 2 of 4: Difficulty'
                    : _createQuizStep == _createStepQuizType
                    ? 'Step 3 of 4: Quiz Type'
                    : (_usesOfflineExtraction
                          ? 'Step 4 of 4: Extract and Build'
                          : 'Step 4 of 4: Upload and Generate');
                final isFinalStep = _createQuizStep == _createStepContent;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          onPressed: (_isExtracting || _isGenerating)
                              ? null
                              : _previousCreateQuizStep,
                          icon: const Icon(Icons.arrow_back_rounded),
                          tooltip: 'Back',
                        ),
                        Expanded(
                          child: Text(
                            'Create a Quiz',
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                        TextButton(
                          onPressed: (_isExtracting || _isGenerating)
                              ? null
                              : _closeCreateQuizFlow,
                          child: const Text('Cancel'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(_cardRadius),
                      ),
                      color: theme.colorScheme.primaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(stepLabel, style: theme.textTheme.titleMedium),
                            const SizedBox(height: 6),
                            Text(
                              _setupStatus,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: SingleChildScrollView(
                        child: _buildCreateQuizStepContent(theme, editorHeight),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed:
                                (_isExtracting ||
                                    _isGenerating ||
                                    _isActionGateBusy)
                                ? null
                                : _previousCreateQuizStep,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, _buttonHeight),
                            ),
                            child: Text(
                              _createQuizStep == _createStepTitle
                                  ? 'Back'
                                  : 'Previous',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed:
                                (_isExtracting ||
                                    _isGenerating ||
                                    _isActionGateBusy ||
                                    !_isCurrentCreateStepReady())
                                ? null
                                : _nextCreateQuizStep,
                            icon: Icon(
                              isFinalStep
                                  ? Icons.auto_awesome_rounded
                                  : Icons.arrow_forward_rounded,
                            ),
                            label: Text(
                              isFinalStep ? _generateButtonLabel() : 'Next',
                            ),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, _buttonHeight),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              }

              return SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(_cardRadius),
                      ),
                      color: theme.colorScheme.surfaceContainerHighest,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            if (_isExtracting || _isGenerating)
                              const SizedBox(
                                height: 16,
                                width: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                ),
                              )
                            else
                              const Icon(Icons.check_circle_outline_rounded),
                            const SizedBox(width: 10),
                            Expanded(child: Text(_setupStatus)),
                          ],
                        ),
                      ),
                    ),
                    if (_weakTopics.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Weak topics: ${_weakTopics.map((e) => e.topic).join(', ')}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    _buildAdRequirementCard(
                      theme,
                      action: QuizAdAction.createQuiz,
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed:
                            (_isExtracting ||
                                _isGenerating ||
                                _isActionGateBusy)
                            ? null
                            : _handleCreateQuizPressed,
                        icon: const Icon(Icons.add_circle_outline_rounded),
                        label: const Text('Watch Ad to Create Quiz'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, _buttonHeight),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed:
                            _isExtracting ||
                                _isGenerating ||
                                _isWeakRegenerating ||
                                _isActionGateBusy
                            ? null
                            : _regenerateWeakTopicsOnly,
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text(
                          _isWeakRegenerating
                              ? 'Regenerating weak topics...'
                              : 'Regenerate weak-topic questions',
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, _buttonHeight),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildSourceFileQuizSetsList(theme, listHeight),
                  ],
                ),
              );
            },
          ),
        ),
      );
    }

    final highlightedTitle =
        widget.guidedMode &&
        _guidedStep == _guidedStepTitle &&
        !_guidedCompleted;
    final highlightedDifficulty =
        widget.guidedMode &&
        _guidedStep == _guidedStepDifficulty &&
        !_guidedCompleted;
    final highlightedQuizType =
        widget.guidedMode &&
        _guidedStep == _guidedStepQuizType &&
        !_guidedCompleted;
    final highlightedContent =
        widget.guidedMode &&
        _guidedStep == _guidedStepContent &&
        !_guidedCompleted;
    final highlightedGenerate =
        widget.guidedMode &&
        _guidedStep == _guidedStepGenerate &&
        !_guidedCompleted;
    final showGenerateRow =
        !widget.guidedMode || _guidedStep == _guidedStepGenerate;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (widget.guidedMode) ...[
              Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(_cardRadius),
                ),
                color: theme.colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '2-minute setup: Step ${_guidedStep + 1}/5',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(_setupStatus, style: theme.textTheme.bodyMedium),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compactHeight = constraints.maxHeight < 760;
                  final editorHeight = compactHeight ? 180.0 : 240.0;
                  final listHeight = compactHeight ? 180.0 : 240.0;

                  return SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _GuidedStepOutline(
                          highlighted: highlightedTitle,
                          child: TextField(
                            controller: _titleController,
                            onChanged: (_) => _handleInteractiveInputChanged(),
                            decoration: InputDecoration(
                              labelText: 'Study file title',
                              border: const OutlineInputBorder(),
                              enabledBorder: highlightedTitle
                                  ? const OutlineInputBorder(
                                      borderSide: BorderSide(
                                        color: Colors.green,
                                        width: 2,
                                      ),
                                    )
                                  : null,
                              focusedBorder: highlightedTitle
                                  ? const OutlineInputBorder(
                                      borderSide: BorderSide(
                                        color: Colors.green,
                                        width: 2.2,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        _GuidedStepOutline(
                          highlighted: highlightedDifficulty,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  'Difficulty',
                                  style: theme.textTheme.labelLarge,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _DifficultyChip(
                                    label: 'Easy',
                                    selected:
                                        _difficulty == 'easy' && !_exactMode,
                                    onTap: () => _handleDifficultySelected(
                                      'easy',
                                      false,
                                    ),
                                  ),
                                  _DifficultyChip(
                                    label: 'Medium',
                                    selected:
                                        _difficulty == 'medium' && !_exactMode,
                                    onTap: () => _handleDifficultySelected(
                                      'medium',
                                      false,
                                    ),
                                  ),
                                  _DifficultyChip(
                                    label: 'Hard',
                                    selected:
                                        _difficulty == 'hard' && !_exactMode,
                                    onTap: () => _handleDifficultySelected(
                                      'hard',
                                      false,
                                    ),
                                  ),
                                  _DifficultyChip(
                                    label: 'Exact',
                                    selected: _exactMode,
                                    onTap: () => _handleDifficultySelected(
                                      'exact',
                                      true,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _difficultyGuidanceText(),
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        _GuidedStepOutline(
                          highlighted: highlightedQuizType,
                          child: _buildQuizTypeSelectionContent(
                            theme,
                            guidedExperience: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Card(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(_cardRadius),
                          ),
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                if (_isExtracting || _isGenerating)
                                  const SizedBox(
                                    height: 16,
                                    width: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                    ),
                                  )
                                else
                                  const Icon(
                                    Icons.check_circle_outline_rounded,
                                  ),
                                const SizedBox(width: 10),
                                Expanded(child: Text(_setupStatus)),
                              ],
                            ),
                          ),
                        ),
                        if (_weakTopics.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'Weak topics: ${_weakTopics.map((e) => e.topic).join(', ')}',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ),
                        const SizedBox(height: 10),
                        _GuidedStepOutline(
                          highlighted: highlightedContent,
                          child: _buildContentComposer(
                            theme,
                            editorHeight,
                            guidedExperience: true,
                          ),
                        ),
                        if (showGenerateRow) ...[
                          const SizedBox(height: 10),
                          _GuidedStepOutline(
                            highlighted: highlightedGenerate,
                            child: Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    onPressed:
                                        _isExtracting ||
                                            _isGenerating ||
                                            _isWeakRegenerating ||
                                            _isActionGateBusy
                                        ? null
                                        : () => _generate(
                                            guidedStep:
                                                widget.guidedMode &&
                                                !_guidedCompleted,
                                          ),
                                    icon: const Icon(
                                      Icons.auto_awesome_rounded,
                                    ),
                                    label: Text(_generateButtonLabel()),
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(0, _buttonHeight),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (!widget.guidedMode) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed:
                                  _isExtracting ||
                                      _isGenerating ||
                                      _isWeakRegenerating ||
                                      _isActionGateBusy
                                  ? null
                                  : _regenerateWeakTopicsOnly,
                              icon: const Icon(Icons.refresh_rounded),
                              label: Text(
                                _isWeakRegenerating
                                    ? 'Regenerating weak topics...'
                                    : 'Regenerate weak-topic questions',
                              ),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, _buttonHeight),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Source file quiz sets',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (!widget.guidedMode)
                          SizedBox(
                            height: listHeight,
                            child: _files.isEmpty
                                ? const Center(
                                    child: Text('No uploaded files yet.'),
                                  )
                                : ListView.builder(
                                    itemCount: _files.length,
                                    itemBuilder: (context, index) {
                                      final file = _files[index];
                                      return Card(
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            _cardRadius,
                                          ),
                                        ),
                                        child: ListTile(
                                          title: Text(file.fileName),
                                          subtitle: Text(
                                            'Type: ${file.fileType}',
                                          ),
                                          trailing: Wrap(
                                            spacing: 8,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              IconButton(
                                                tooltip:
                                                    'Remove source quiz set',
                                                onPressed: () =>
                                                    _deleteSourceFileQuizSet(
                                                      file,
                                                    ),
                                                icon: const Icon(
                                                  Icons.delete_outline_rounded,
                                                ),
                                              ),
                                              FilledButton.tonal(
                                                onPressed: () {
                                                  Navigator.of(context).push(
                                                    MaterialPageRoute(
                                                      builder: (_) => QuizUnlockScreen(
                                                        packageName:
                                                            'manual.practice.session',
                                                        requiredCorrectAnswers:
                                                            3,
                                                        initialDifficulty:
                                                            _difficulty,
                                                        initialSourceFile:
                                                            file.fileName,
                                                        initialQuizTypeIds:
                                                            _selectedQuizTypes
                                                                .map(
                                                                  (e) => e.id,
                                                                )
                                                                .toList(),
                                                      ),
                                                    ),
                                                  );
                                                },
                                                child: const Text('Start Quiz'),
                                                style: FilledButton.styleFrom(
                                                  minimumSize: const Size(
                                                    0,
                                                    _buttonHeight,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                          ),
                        if (widget.guidedMode)
                          Text(
                            'After your first quiz, attach it in Locked Apps.',
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (widget.guidedMode &&
                !_guidedCompleted &&
                _guidedStep != _guidedStepGenerate) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(_cardRadius),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: _guidedStep == _guidedStepDifficulty
                    ? Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _confirmDifficultySelection,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, _buttonHeight),
                              ),
                              child: const Text('Okay'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              onPressed: _isCurrentGuidedStepReady()
                                  ? _goToNextGuidedStep
                                  : null,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, _buttonHeight),
                              ),
                              child: const Text('Next'),
                            ),
                          ),
                        ],
                      )
                    : FilledButton(
                        onPressed: _isCurrentGuidedStepReady()
                            ? _goToNextGuidedStep
                            : null,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(
                            double.infinity,
                            _buttonHeight,
                          ),
                        ),
                        child: const Text('Next'),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String? _extractFileName(String? path) {
    if (path == null || path.trim().isEmpty) {
      return null;
    }
    final normalized = path.replaceAll('\\', '/');
    final parts = normalized.split('/');
    return parts.isEmpty ? null : parts.last;
  }

  String _extractExtension(String fileNameOrPath) {
    final normalized = fileNameOrPath.replaceAll('\\', '/').trim();
    if (normalized.isEmpty) {
      return '';
    }
    final last = normalized.split('/').last;
    final dot = last.lastIndexOf('.');
    if (dot < 0 || dot == last.length - 1) {
      return '';
    }
    return last.substring(dot + 1).toLowerCase();
  }

  String _normalizeUploadExtension(String ext) {
    final normalized = ext.trim().toLowerCase().replaceAll('.', '');
    if (normalized == 'docs') {
      // Treat .docs as modern Word package for acceptance/extraction hints.
      return 'docx';
    }
    return normalized;
  }

  String _inferUploadExtension(PlatformFile file) {
    final fromExtensionField = _normalizeUploadExtension(file.extension ?? '');
    if (fromExtensionField.isNotEmpty) {
      return fromExtensionField;
    }

    final fromName = _normalizeUploadExtension(_extractExtension(file.name));
    if (fromName.isNotEmpty) {
      return fromName;
    }

    final fromPath = _normalizeUploadExtension(
      _extractExtension(file.path ?? ''),
    );
    if (fromPath.isNotEmpty) {
      return fromPath;
    }

    return '';
  }

  String _buildFileNameHint(String rawName, String extension) {
    final cleaned = rawName.trim().isEmpty ? 'uploaded_file' : rawName.trim();
    if (_extractExtension(cleaned).isNotEmpty || extension.isEmpty) {
      return cleaned;
    }
    return '$cleaned.$extension';
  }

  Future<String?> _resolvePickedFilePath(
    PlatformFile file, {
    String? preferredExtension,
  }) async {
    final directPath = file.path;
    if (directPath != null && directPath.trim().isNotEmpty) {
      return directPath;
    }

    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      return null;
    }

    try {
      final ext = _normalizeUploadExtension(
        preferredExtension ?? _inferUploadExtension(file),
      );
      final suffix = ext.isEmpty ? '' : '.$ext';
      final tempPath =
          '${Directory.systemTemp.path}/lockin_upload_${DateTime.now().microsecondsSinceEpoch}$suffix';
      final out = File(tempPath);
      await out.writeAsBytes(bytes, flush: true);
      return out.path;
    } catch (_) {
      return null;
    }
  }
}

class _ModeHintChip extends StatelessWidget {
  const _ModeHintChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _DifficultyChip extends StatelessWidget {
  const _DifficultyChip({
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
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    );
  }
}

class _QuizTypeOptionTile extends StatelessWidget {
  const _QuizTypeOptionTile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.guided,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool guided;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final accent = guided ? colorScheme.primary : colorScheme.secondary;
    return AnimatedScale(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      scale: selected ? 1.03 : 1,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: selected
                  ? accent.withValues(alpha: 0.14)
                  : colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected ? accent : colorScheme.outlineVariant,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: selected
                        ? accent.withValues(alpha: 0.16)
                        : Colors.white.withValues(alpha: 0.62),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 18, color: accent),
                ),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: selected ? accent : colorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuizTypeExampleCard extends StatelessWidget {
  const _QuizTypeExampleCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            accentColor.withValues(alpha: 0.12),
            theme.colorScheme.surfaceContainerHighest,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accentColor.withValues(alpha: 0.16)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Icon(icon, color: accentColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(subtitle, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GuideCoachCard extends StatelessWidget {
  const _GuideCoachCard({
    required this.accentColor,
    required this.title,
    required this.message,
  });

  final Color accentColor;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accentColor.withValues(alpha: 0.18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Icon(Icons.auto_awesome_rounded, color: accentColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: accentColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                _TypewriterText(
                  key: ValueKey<String>(message),
                  text: message,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GuideBadge extends StatelessWidget {
  const _GuideBadge({
    required this.icon,
    required this.label,
    required this.selected,
    required this.color,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: selected
            ? color.withValues(alpha: 0.14)
            : color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: selected ? color : color.withValues(alpha: 0.16),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _TypewriterText extends StatelessWidget {
  const _TypewriterText({super.key, required this.text, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final totalLength = text.length;
    return TweenAnimationBuilder<double>(
      key: key,
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) {
        final visibleLength = (totalLength * value)
            .clamp(0, totalLength)
            .toInt();
        return Text(text.substring(0, visibleLength), style: style);
      },
    );
  }
}

class _GuidedStepOutline extends StatelessWidget {
  const _GuidedStepOutline({required this.highlighted, required this.child});

  final bool highlighted;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!highlighted) {
      return child;
    }

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.green, width: 2),
        borderRadius: BorderRadius.circular(AppLayoutTokens.cardRadius),
      ),
      child: child,
    );
  }
}
