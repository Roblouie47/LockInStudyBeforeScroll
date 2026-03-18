import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/db/database_helper.dart';
import '../../../core/models/models.dart';
import '../../../core/models/quiz_type.dart';
import '../../../core/widgets/modern_toast.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/services/billing_service.dart';
import '../../../core/services/file_text_extraction_service.dart';
import '../../../core/services/note_to_quiz_service.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/services/quiz_personalization_service.dart';
import '../../../core/services/sync_queue_service.dart';
import '../../quiz/presentation/quiz_unlock_screen.dart';
import 'quiz_set_editor_screen.dart';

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

class _StudyUploadScreenState extends State<StudyUploadScreen> {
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
  String _setupStatus = 'Ready to upload and generate quiz questions.';
  BillingSnapshot? _billingSnapshot;
  List<WeakTopicPerformance> _weakTopics = const [];
  bool _creatingQuizFlow = false;
  int _createQuizStep = _createStepTitle;
  int _guidedStep = _guidedStepTitle;
  bool _guidedDifficultyChosen = false;
  bool _guidedCompleted = false;
  bool _aiOnlyMode = false;

  @override
  void initState() {
    super.initState();
    _titleController.addListener(_handleTitleChanged);
    _textController.addListener(_handleNotesChanged);
    if (widget.guidedMode) {
      _selectedQuizTypes = <QuizType>{};
      _setupStatus =
          'Step 1: Enter a study file title to start your guided setup.';
    }
    _initializeQuizTypeDefaults();
    _loadFiles();
    _loadBilling();
    _loadWeakTopics();
  }

  Future<void> _setAiOnlyMode(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_aiOnlyModeKey, value);
    if (!mounted) {
      return;
    }
    setState(() => _aiOnlyMode = value);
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
      _selectedQuizTypes =
          isFirstTimeUser ? <QuizType>{} : Set<QuizType>.from(allQuizTypes());
    });
  }

  @override
  void dispose() {
    _titleController.removeListener(_handleTitleChanged);
    _textController.removeListener(_handleNotesChanged);
    _titleController.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _handleTitleChanged() {
    _refreshGuidedStep();
  }

  void _handleNotesChanged() {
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
        ? 'Guided setup completed. Next: add your quiz to lock settings and choose apps to lock.'
        : _guidedInstructionForStep(_guidedStep);
    if (_setupStatus != nextStatus) {
      setState(() {
        _setupStatus = nextStatus;
      });
    }
  }

  bool _isCurrentGuidedStepReady() {
    switch (_guidedStep) {
      case _guidedStepTitle:
        return _titleController.text.trim().isNotEmpty;
      case _guidedStepDifficulty:
        return _guidedDifficultyChosen;
      case _guidedStepQuizType:
        return _selectedQuizTypes.isNotEmpty;
      case _guidedStepContent:
        return _textController.text.trim().isNotEmpty ||
            _selectedFilePath != null;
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
      _setupStatus = 'Difficulty saved. Tap Next to continue to quiz types.';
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
            'Now go to Locked Apps, choose the app you want to lock, then pick your generated quiz type and save. After that, start protection from Home.',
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
        return 'Step 1: Enter your study file title.';
      case _guidedStepDifficulty:
        return 'Step 2: Choose your quiz difficulty level.';
      case _guidedStepQuizType:
        return 'Step 3: Select at least one quiz type you want to practice.';
      case _guidedStepContent:
        return 'Step 4: Upload a file or type notes so quiz content can be generated.';
      case _guidedStepGenerate:
        return 'Step 5: Generate your quiz to finish guided setup.';
      default:
        return 'Complete each guided step to continue.';
    }
  }

  String _difficultyGuidanceText() {
    switch (_difficulty) {
      case 'easy':
        return 'Easy: mostly direct recall and simple definitions. Good for first-pass review.';
      case 'hard':
        return 'Hard: deeper reasoning and tougher distractors. Best when you want exam-level challenge.';
      case 'exact':
        return 'Exact: questions stay closely aligned with the exact wording and facts from your uploaded file or typed notes.';
      case 'medium':
      default:
        return 'Medium: balanced recall and understanding checks. Good default for daily study.';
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
      if (widget.guidedMode) {
        _guidedDifficultyChosen = true;
      }
    });
    _refreshGuidedStep();
    onUpdated?.call();
  }

  String _quizTypeExampleText(QuizType type) {
    switch (type) {
      case QuizType.multipleChoice:
        return 'Multiple Choice example:\n"Which study method best improves long-term retention?"\nYou choose one best answer from the options.';
      case QuizType.fillInTheBlanks:
        return 'Fill-in-the-Blanks example:\n"Spaced _____ improves memory retention."\nYou complete missing words from your notes.';
      case QuizType.matching:
        return 'Matching example:\n"Match the term to its definition or related event."\nYou identify the correct pair.';
      case QuizType.multipleResponse:
        return 'Multiple Response example:\n"Which options are all valid study triggers from your notes?"\nYou identify the option that contains all correct items.';
      case QuizType.identification:
        return 'Identification example:\n"Identify the term that means studying in focused short sessions."\nYou recall key terms or missing words.';
      case QuizType.evaluation:
        return 'Evaluation example:\n"Which strategy best improves retention after reading a topic?"\nYou choose the best reasoning-based answer.';
      case QuizType.trueFalse:
        return 'True/False example:\n"True or False: Reviewing notes once is enough for long-term retention."\nYou quickly verify factual correctness.';
      case QuizType.flashcard:
        return 'Flashcard example:\nFront: "Spaced repetition"\nBack: "Reviewing at increasing intervals to strengthen memory."\nYou practice active recall with quick card flips.';
    }
  }

  Future<void> _showQuizTypeGuideIfNeeded(
    QuizType type, {
    bool alwaysShowInGuidedSetup = false,
  }) async {
    if (!widget.guidedMode) {
      return;
    }
    final shouldShow = alwaysShowInGuidedSetup
        ? true
        : await OnboardingService.consumeQuizTypeGuideFlag(type.id);
    if (!shouldShow || !mounted) {
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text('${type.label} quiz type'),
          content: Text(_quizTypeExampleText(type)),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Okay'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _loadFiles() async {
    final files = await _db.getStudyFiles();
    if (!mounted) {
      return;
    }
    setState(() => _files = files);
  }

  Future<void> _loadBilling() async {
    final hasAccess = await BillingService.hasEntitlementAccess();
    final snapshot =
        await BillingService.getSnapshot(refreshIfStale: !hasAccess);
    if (!mounted) {
      return;
    }
    setState(() => _billingSnapshot = snapshot);
  }

  Future<void> _loadWeakTopics() async {
    final weakTopics = await QuizPersonalizationService.getWeakTopics();
    if (!mounted) {
      return;
    }
    setState(() => _weakTopics = weakTopics);
  }

  Future<void> _deleteSourceFileQuizSet(StudyFileModel file) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Remove source quiz set?'),
          content: Text(
            'This will remove "${file.fileName}" and all quiz questions generated from this source file.',
          ),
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

      final stillExists = _files.any((f) =>
          f.fileName.trim().toLowerCase() ==
          file.fileName.trim().toLowerCase());
      if (stillExists) {
        ModernToast.show(
          context,
          message:
              'Could not remove ${file.fileName}. Please retry. If the name was edited, open Quiz Set Manager and save once, then remove again.',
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
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => QuizSetEditorScreen(initialFile: file),
      ),
    );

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

  bool get _canUsePremium =>
      _billingSnapshot != null &&
      _billingSnapshot!.verifiedPurchase &&
      (_billingSnapshot!.storeAvailable ||
          _billingSnapshot!.offlineGraceActive);

  String _buildExtractionHintMessage(String fileNameOrPath) {
    final fileName = _extractFileName(fileNameOrPath) ?? fileNameOrPath;
    final ext = _extractExtension(fileName).toLowerCase();
    if (ext == 'pdf') {
      return 'Could not extract readable text from $fileName. If this PDF is image-based, run OCR first, then upload again.';
    }
    if (ext == 'doc' || ext == 'docx' || ext == 'docm' || ext == 'gdoc') {
      return 'Could not extract readable text from $fileName. Re-save the file as .docx in Microsoft Word or Google Docs, then retry.';
    }
    if (ext == 'ppt' || ext == 'pptx' || ext == 'pptm') {
      return 'Could not extract readable text from $fileName. Ensure slide text is editable (not flattened images), then upload again.';
    }
    if (_supportedUploadExtensions.contains(ext)) {
      return 'Could not read text from $fileName. Save the notes as UTF-8 plain text and retry.';
    }
    return 'Could not extract readable text from $fileName. Retry with another copy, or export Google Docs as .docx/.pdf before uploading.';
  }

  Future<bool> _ensurePremiumAccess() async {
    final hasAccess = await BillingService.hasEntitlementAccess();
    if (!mounted) {
      return hasAccess;
    }
    final snapshot =
        await BillingService.getSnapshot(refreshIfStale: !hasAccess);
    if (mounted) {
      setState(() => _billingSnapshot = snapshot);
    }
    return hasAccess;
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
              'Unsupported file type. Upload PDF, Word (.doc/.docx), PowerPoint (.ppt/.pptx), or text notes (.txt/.md).';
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
          _setupStatus =
              'Upload failed. Could not open the selected file. Please retry.';
        });
        ModernToast.show(
          context,
          message:
              'Unable to read the selected file from storage provider. Retry and choose the file again.',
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
        _setupStatus = 'File ready. Generate quiz questions to continue setup.';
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
    final premiumOk = await _ensurePremiumAccess();
    if (!premiumOk) {
      if (mounted) {
        setState(() =>
            _setupStatus = 'Unable to verify access right now. Please retry.');
      }
      return false;
    }

    final title = _titleController.text.trim();
    final text = _textController.text;
    if (title.isEmpty && text.trim().isEmpty && _selectedFilePath == null) {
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
        _setupStatus = 'Generating quiz questions...';
      });
      ModernToast.show(
        context,
        message: 'Generating quiz questions...',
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
          'created_at': DateTime.now().toIso8601String(),
        },
      );
      setState(() {
        _setupStatus = 'Quiz generated. Start any quiz set to complete setup.';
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
      setState(() =>
          _setupStatus = 'Generation failed. Review content and try again.');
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
                              'Final questions: ${result.reportCard.finalQuestionCount}'),
                          Text(
                              'Accepted count: ${result.reportCard.acceptedCount}'),
                          Text(
                              'Relevance score: ${pct(result.reportCard.relevanceScore * 100)}'),
                          Text(
                              'Topic coverage: ${pct(result.reportCard.coveragePercent)}'),
                          Text(
                              'Coverage score: ${result.reportCard.coverageScore.toStringAsFixed(2)}'),
                          Text(
                              'Duplicates removed: ${pct(result.reportCard.duplicateRemovedPercent)}'),
                          Text(
                              'Rejected off-topic: ${result.reportCard.rejectedCountOffTopic}'),
                          Text(
                              'Rejected duplicate (same type): ${result.reportCard.rejectedCountDuplicateSameType}'),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'AI mode: If GPT4All local API is running at http://127.0.0.1:4891, generation uses it first; otherwise it safely falls back to built-in offline generation.',
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Per-question source evidence',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  if (result.evidence.isEmpty)
                    const Text('No source evidence snippets were available.'),
                  ...result.evidence.take(10).map(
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
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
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
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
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
    final premiumOk = await _ensurePremiumAccess();
    if (!premiumOk) {
      if (mounted) {
        setState(() =>
            _setupStatus = 'Unable to verify access right now. Please retry.');
      }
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
              _selectedFilePath!))
          .trim();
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
          setState(() => _setupStatus =
              'No weak-topic questions could be generated from current notes.');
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
        setState(() => _setupStatus =
            'Weak-topic-only questions regenerated successfully.');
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
      _setupStatus = 'Ready to upload and generate quiz questions.';
    });
  }

  bool _isCurrentCreateStepReady() {
    switch (_createQuizStep) {
      case _createStepTitle:
        return _titleController.text.trim().isNotEmpty;
      case _createStepDifficulty:
        return true;
      case _createStepQuizType:
        return _selectedQuizTypes.isNotEmpty;
      case _createStepContent:
        return _titleController.text.trim().isNotEmpty &&
            (_textController.text.trim().isNotEmpty ||
                _selectedFilePath != null);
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
          _setupStatus = 'Step 4: Upload/extract content, then generate quiz.';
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

  Future<void> _openCreateQuizWizardPage() async {
    if (!mounted) {
      return;
    }

    setState(() {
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
                          : 'Step 4 of 4: Extract and Generate';

              Future<void> goNext() async {
                final shouldClose = await _nextCreateQuizStep();
                if (!wizardContext.mounted) {
                  return;
                }
                if (shouldClose) {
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
                appBar: AppBar(
                  title: const Text('Create a Quiz'),
                ),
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
                                Text(stepLabel,
                                    style: theme.textTheme.titleMedium),
                                const SizedBox(height: 6),
                                Text(_setupStatus,
                                    style: theme.textTheme.bodyMedium),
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
                        if (!_canUsePremium)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Card(
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(_cardRadius),
                              ),
                              color: theme.colorScheme.errorContainer,
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                  _billingSnapshot?.statusMessage ??
                                      'Premium verification is required to generate quizzes from uploads.',
                                ),
                              ),
                            ),
                          ),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: (_isExtracting || _isGenerating)
                                    ? null
                                    : goBack,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, _buttonHeight),
                                ),
                                child: Text(_createQuizStep == _createStepTitle
                                    ? 'Back'
                                    : 'Previous'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: (_isExtracting ||
                                        _isGenerating ||
                                        !_isCurrentCreateStepReady())
                                    ? null
                                    : goNext,
                                icon: Icon(isFinalStep
                                    ? Icons.auto_awesome_rounded
                                    : Icons.arrow_forward_rounded),
                                label: Text(
                                  isFinalStep
                                      ? (_isGenerating
                                          ? 'Generating...'
                                          : 'Generate quiz')
                                      : 'Next',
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
  }

  Widget _buildSourceFileQuizSetsList(ThemeData theme, double listHeight) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Source file quiz sets',
          style: theme.textTheme.titleMedium,
        ),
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

  Widget _buildCreateQuizStepContent(
    ThemeData theme,
    double editorHeight, {
    VoidCallback? onUiChanged,
  }) {
    if (_createQuizStep == _createStepTitle) {
      return TextField(
        controller: _titleController,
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
          Text(
            'Difficulty',
            style: theme.textTheme.labelLarge,
          ),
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
          Text(
            _difficultyGuidanceText(),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Card(
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(_cardRadius),
              side: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
            child: SwitchListTile.adaptive(
              value: _aiOnlyMode,
              onChanged: _setAiOnlyMode,
              title: const Text('AI-only mode (GPT4All required)'),
              subtitle: const Text(
                'When enabled, generation fails if GPT4All local API cannot return a valid quiz matching selected difficulty and quiz types.',
              ),
            ),
          ),
        ],
      );
    }

    if (_createQuizStep == _createStepQuizType) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Quiz types (single or mixed)',
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: studyQuizTypes().map((type) {
              final selected = _selectedQuizTypes.contains(type);
              return FilterChip(
                label: Text(type.label),
                selected: selected,
                visualDensity: VisualDensity.compact,
                onSelected: (value) {
                  setState(() {
                    if (value) {
                      _selectedQuizTypes = {
                        ..._selectedQuizTypes,
                        type,
                      };
                      _quizTypeQuestionCounts[type] = _countForQuizType(type);
                    } else {
                      final next = {..._selectedQuizTypes}..remove(type);
                      _selectedQuizTypes = next;
                      _quizTypeQuestionCounts.remove(type);
                    }
                  });
                  onUiChanged?.call();
                },
              );
            }).toList(),
          ),
          if (_selectedQuizTypes.isNotEmpty) ...[
            const SizedBox(height: 10),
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
                      side: BorderSide(
                        color: theme.colorScheme.outlineVariant,
                      ),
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
                            icon:
                                const Icon(Icons.remove_circle_outline_rounded),
                          ),
                          SizedBox(
                            width: 46,
                            child: Text(
                              '$current',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Upload PDF, Word, or PowerPoint files, or type notes manually.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: editorHeight,
          child: TextField(
            controller: _textController,
            maxLines: null,
            expands: true,
            decoration: const InputDecoration(
              labelText: 'Extracted text or plain notes',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _isExtracting || _isGenerating ? null : _pickFile,
            icon: const Icon(Icons.upload_file_rounded),
            label: const Text('Upload file'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, _buttonHeight),
            ),
          ),
        ),
      ],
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
                            Text('Quick setup',
                                style: theme.textTheme.titleMedium),
                            const SizedBox(height: 6),
                            Text(
                              'Tap Create a Quiz to start step-by-step setup: Title -> Difficulty -> Quiz Type -> Extract/Upload/Generate.',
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
                                child:
                                    CircularProgressIndicator(strokeWidth: 2.2),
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
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: (_isExtracting || _isGenerating)
                            ? null
                            : _openCreateQuizWizardPage,
                        icon: const Icon(Icons.add_circle_outline_rounded),
                        label: const Text('Create a Quiz'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, _buttonHeight),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildSourceFileQuizSetsList(theme, listHeight),
                    const SizedBox(height: 10),
                    Text(
                      'After generating your first quiz, go to Locked Apps to attach the quiz and set lock rules.',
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
                            : 'Step 4 of 4: Upload and Generate';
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
                            Text(_setupStatus,
                                style: theme.textTheme.bodyMedium),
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
                    if (!_canUsePremium)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Card(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(_cardRadius),
                          ),
                          color: theme.colorScheme.errorContainer,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text(
                              _billingSnapshot?.statusMessage ??
                                  'Premium verification is required to generate quizzes from uploads.',
                            ),
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: (_isExtracting || _isGenerating)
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
                            onPressed: (_isExtracting ||
                                    _isGenerating ||
                                    !_isCurrentCreateStepReady())
                                ? null
                                : _nextCreateQuizStep,
                            icon: Icon(
                              isFinalStep
                                  ? Icons.auto_awesome_rounded
                                  : Icons.arrow_forward_rounded,
                            ),
                            label: Text(
                              isFinalStep
                                  ? (_isGenerating
                                      ? 'Generating...'
                                      : 'Generate quiz')
                                  : 'Next',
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
                                child:
                                    CircularProgressIndicator(strokeWidth: 2.2),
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
                            'Current weak topics: ${_weakTopics.map((e) => e.topic).join(', ')}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: (_isExtracting || _isGenerating)
                            ? null
                            : _openCreateQuizWizardPage,
                        icon: const Icon(Icons.add_circle_outline_rounded),
                        label: const Text('Create a Quiz'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, _buttonHeight),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _isExtracting ||
                                _isGenerating ||
                                _isWeakRegenerating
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

    final highlightedTitle = widget.guidedMode &&
        _guidedStep == _guidedStepTitle &&
        !_guidedCompleted;
    final highlightedDifficulty = widget.guidedMode &&
        _guidedStep == _guidedStepDifficulty &&
        !_guidedCompleted;
    final highlightedQuizType = widget.guidedMode &&
        _guidedStep == _guidedStepQuizType &&
        !_guidedCompleted;
    final highlightedContent = widget.guidedMode &&
        _guidedStep == _guidedStepContent &&
        !_guidedCompleted;
    final highlightedGenerate = widget.guidedMode &&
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
                      Text('2-minute setup: Step ${_guidedStep + 1}/5',
                          style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Text(
                        _setupStatus,
                        style: theme.textTheme.bodyMedium,
                      ),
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
                                        'easy', false),
                                  ),
                                  _DifficultyChip(
                                    label: 'Medium',
                                    selected:
                                        _difficulty == 'medium' && !_exactMode,
                                    onTap: () => _handleDifficultySelected(
                                        'medium', false),
                                  ),
                                  _DifficultyChip(
                                    label: 'Hard',
                                    selected:
                                        _difficulty == 'hard' && !_exactMode,
                                    onTap: () => _handleDifficultySelected(
                                        'hard', false),
                                  ),
                                  _DifficultyChip(
                                    label: 'Exact',
                                    selected: _exactMode,
                                    onTap: () => _handleDifficultySelected(
                                        'exact', true),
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
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  'Quiz types (single or mixed)',
                                  style: theme.textTheme.labelLarge,
                                ),
                              ),
                              if (widget.guidedMode)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text(
                                    'Tap any quiz type to see a quick guide before confirming your choice.',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: studyQuizTypes().map((type) {
                                  final selected =
                                      _selectedQuizTypes.contains(type);
                                  return FilterChip(
                                    label: Text(type.label),
                                    selected: selected,
                                    visualDensity: VisualDensity.compact,
                                    onSelected: (value) {
                                      setState(() {
                                        if (value) {
                                          _selectedQuizTypes = {
                                            ..._selectedQuizTypes,
                                            type,
                                          };
                                          _quizTypeQuestionCounts[type] =
                                              _countForQuizType(type);
                                        } else {
                                          final next = {..._selectedQuizTypes}
                                            ..remove(type);
                                          _selectedQuizTypes = next;
                                          _quizTypeQuestionCounts.remove(type);
                                        }
                                      });
                                      _refreshGuidedStep();
                                      _showQuizTypeGuideIfNeeded(
                                        type,
                                        alwaysShowInGuidedSetup: true,
                                      );
                                    },
                                  );
                                }).toList(),
                              ),
                              if (_selectedQuizTypes.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Text(
                                  'Questions per quiz type (max 100 each)',
                                  style: theme.textTheme.bodySmall,
                                ),
                                const SizedBox(height: 8),
                                Column(
                                  children: _selectedQuizTypes
                                      .toList(growable: false)
                                      .map((type) {
                                    final current = _countForQuizType(type);
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Card(
                                        margin: EdgeInsets.zero,
                                        elevation: 0,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                              _cardRadius),
                                          side: BorderSide(
                                            color: theme
                                                .colorScheme.outlineVariant,
                                          ),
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
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: 'Decrease',
                                                onPressed: current > 1
                                                    ? () =>
                                                        _setCountForQuizType(
                                                          type,
                                                          current - 1,
                                                        )
                                                    : null,
                                                icon: const Icon(Icons
                                                    .remove_circle_outline_rounded),
                                              ),
                                              SizedBox(
                                                width: 46,
                                                child: Text(
                                                  '$current',
                                                  textAlign: TextAlign.center,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: 'Increase',
                                                onPressed: current < 100
                                                    ? () =>
                                                        _setCountForQuizType(
                                                          type,
                                                          current + 1,
                                                        )
                                                    : null,
                                                icon: const Icon(Icons
                                                    .add_circle_outline_rounded),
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
                                        strokeWidth: 2.2),
                                  )
                                else
                                  const Icon(
                                      Icons.check_circle_outline_rounded),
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
                                'Current weak topics: ${_weakTopics.map((e) => e.topic).join(', ')}',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ),
                        const SizedBox(height: 10),
                        _GuidedStepOutline(
                          highlighted: highlightedContent,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (widget.guidedMode)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Text(
                                    'You can upload PDF, Word, or PowerPoint files, or type notes manually.',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              SizedBox(
                                height: editorHeight,
                                child: TextField(
                                  controller: _textController,
                                  maxLines: null,
                                  expands: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Extracted text or plain notes',
                                    border: OutlineInputBorder(),
                                    alignLabelWithHint: true,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: _isExtracting || _isGenerating
                                      ? null
                                      : _pickFile,
                                  icon: const Icon(Icons.upload_file_rounded),
                                  label: const Text('Upload file'),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, _buttonHeight),
                                  ),
                                ),
                              ),
                            ],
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
                                    onPressed: _isExtracting ||
                                            _isGenerating ||
                                            _isWeakRegenerating
                                        ? null
                                        : () => _generate(
                                              guidedStep: widget.guidedMode &&
                                                  !_guidedCompleted,
                                            ),
                                    icon:
                                        const Icon(Icons.auto_awesome_rounded),
                                    label: Text(_isGenerating
                                        ? 'Generating...'
                                        : 'Generate quiz'),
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
                              onPressed: _isExtracting ||
                                      _isGenerating ||
                                      _isWeakRegenerating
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
                        if (!_canUsePremium)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Card(
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(_cardRadius),
                              ),
                              color: theme.colorScheme.errorContainer,
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                  _billingSnapshot?.statusMessage ??
                                      'Premium verification is required to generate quizzes from uploads.',
                                ),
                              ),
                            ),
                          ),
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
                                    child: Text('No uploaded files yet.'))
                                : ListView.builder(
                                    itemCount: _files.length,
                                    itemBuilder: (context, index) {
                                      final file = _files[index];
                                      return Card(
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                              _cardRadius),
                                        ),
                                        child: ListTile(
                                          title: Text(file.fileName),
                                          subtitle:
                                              Text('Type: ${file.fileType}'),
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
                                                        file),
                                                icon: const Icon(Icons
                                                    .delete_outline_rounded),
                                              ),
                                              FilledButton.tonal(
                                                onPressed: () {
                                                  Navigator.of(context).push(
                                                    MaterialPageRoute(
                                                      builder: (_) =>
                                                          QuizUnlockScreen(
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
                                                                    (e) => e.id)
                                                                .toList(),
                                                      ),
                                                    ),
                                                  );
                                                },
                                                child: const Text('Start Quiz'),
                                                style: FilledButton.styleFrom(
                                                  minimumSize: const Size(
                                                      0, _buttonHeight),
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
                            'After generating your first quiz, go to Locked Apps to attach the quiz and set lock rules.',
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
                          minimumSize:
                              const Size(double.infinity, _buttonHeight),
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

    final fromPath =
        _normalizeUploadExtension(_extractExtension(file.path ?? ''));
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

class _GuidedStepOutline extends StatelessWidget {
  const _GuidedStepOutline({
    required this.highlighted,
    required this.child,
  });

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
