import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../../../core/config/app_feature_config.dart';
import '../../../core/db/database_helper.dart';
import '../../../core/models/models.dart';
import '../../../core/models/quiz_type.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/widgets/app_surfaces.dart';
import '../../../core/widgets/modern_toast.dart';
import '../../../core/services/app_share_service.dart';
import '../../../core/services/achievement_service.dart';
import '../../../core/services/achievement_unlock_feedback_service.dart';
import '../../../core/services/file_text_extraction_service.dart';
import '../../../core/services/note_to_quiz_service.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/services/operational_event_service.dart';
import '../../../core/services/quiz_action_ad_service.dart';
import '../../../core/services/quiz_generation_feedback_service.dart';
import '../../../core/services/quiz_generation_follow_up_service.dart';
import '../../../core/services/quiz_generation_mode_service.dart';
import '../../../core/services/referral_coupon_service.dart';
import '../../../core/services/source_file_quiz_set_config_service.dart';
import '../../../core/services/sync_queue_service.dart';
import 'quiz_set_editor_screen.dart';

bool hasValidQuizTitleInput(String value) {
  final text = value.trim();
  return text.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(text);
}

bool hasUsableQuizSourceText(String value) {
  return value.trim().isNotEmpty;
}

String suggestedStudyFileTitle(String fileNameOrPath) {
  final normalized = fileNameOrPath.replaceAll('\\', '/').trim();
  if (normalized.isEmpty) {
    return '';
  }
  final fileName = normalized.split('/').last.trim();
  if (fileName.isEmpty) {
    return '';
  }

  final dot = fileName.lastIndexOf('.');
  final withoutExtension = dot > 0
      ? fileName.substring(0, dot).trim()
      : fileName;
  final compact = withoutExtension
      .replaceAll(RegExp(r'[_\-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  if (compact.isNotEmpty && hasValidQuizTitleInput(compact)) {
    return compact;
  }

  final fallbackBase = (compact.isNotEmpty ? compact : withoutExtension)
      .replaceAll(RegExp(r'[^A-Za-z0-9 ]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (fallbackBase.isNotEmpty) {
    return 'Study Notes $fallbackBase';
  }
  return 'Study Notes';
}

String resolveStudyTitleAfterSourceSelection({
  required String currentTitle,
  required String suggestedTitle,
  String? previousAutoSuggestedTitle,
}) {
  final trimmedCurrent = currentTitle.trim();
  final trimmedSuggested = suggestedTitle.trim();
  if (trimmedSuggested.isEmpty) {
    return trimmedCurrent;
  }

  if (trimmedCurrent.isEmpty) {
    return trimmedSuggested;
  }

  final previousAuto = previousAutoSuggestedTitle?.trim() ?? '';
  if (previousAuto.isEmpty) {
    return trimmedCurrent;
  }

  if (trimmedCurrent.toLowerCase() == previousAuto.toLowerCase()) {
    return trimmedSuggested;
  }

  return trimmedCurrent;
}

String buildUniqueStudyFileName({
  required String preferredFileName,
  required Iterable<String> existingFileNames,
}) {
  final preferred = preferredFileName.trim();
  if (preferred.isEmpty) {
    return '';
  }

  final existing = <String>{
    for (final fileName in existingFileNames)
      if (fileName.trim().isNotEmpty) fileName.trim().toLowerCase(),
  };

  if (!existing.contains(preferred.toLowerCase())) {
    return preferred;
  }

  final dot = preferred.lastIndexOf('.');
  final hasExtension = dot > 0 && dot < preferred.length - 1;
  final baseName = hasExtension
      ? preferred.substring(0, dot).trim()
      : preferred;
  final safeBaseName = baseName.isEmpty ? preferred : baseName;
  final extension = hasExtension ? preferred.substring(dot) : '';

  var suffix = 2;
  while (true) {
    final candidate = '$safeBaseName ($suffix)$extension';
    if (!existing.contains(candidate.toLowerCase())) {
      return candidate;
    }
    suffix += 1;
  }
}

String? resolveGeneratedStudyFileName({
  required String title,
  required Iterable<String> existingFileNames,
}) {
  final fallbackTitle = title.trim();
  if (fallbackTitle.isEmpty) {
    return null;
  }

  final sanitized = fallbackTitle
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (sanitized.isEmpty) {
    return null;
  }

  final preferred = _looksLikeNamedFile(sanitized)
      ? sanitized
      : '$sanitized.txt';
  final uniqueName = buildUniqueStudyFileName(
    preferredFileName: preferred,
    existingFileNames: existingFileNames,
  );
  return uniqueName.isEmpty ? null : uniqueName;
}

bool _looksLikeNamedFile(String value) {
  final normalized = value.replaceAll('\\', '/').trim();
  if (normalized.isEmpty) {
    return false;
  }
  final fileName = normalized.split('/').last;
  final dot = fileName.lastIndexOf('.');
  return dot > 0 && dot < fileName.length - 1;
}

const String postExtractionHelperPrompt =
    'Turn the extracted text into plain text using exactly one entry per term '
    'in the format \u201cTerm - definition.\u201d Use each term only once. '
    'The term must appear exactly as written in the extracted text. Do not '
    'rename, generalize, invent, or duplicate terms. Write one direct, '
    'concise definition for each term using the extracted text first. Do not '
    'use outside knowledge unless a term has no clear meaning or no direct '
    'definition in the source. If a term does not have a stated meaning or '
    'definition, give it a short accurate definition based on its immediate '
    'context and the most likely intended meaning. Include all meaningful '
    'terms and all supported facts from the source, but combine all facts for '
    'the same term into one clear definition instead of repeating the term. '
    'Clean spacing, punctuation, and broken extraction without changing the '
    'original term. Output only the final entries in plain text with no '
    'introduction, no conclusion, no headings, no bullets, no numbering, no '
    'notes, and no extra text.';

class CreateQuizHelpVideoConfig {
  const CreateQuizHelpVideoConfig._();

  static const String improveExtractedTextMp4AssetPath =
      'Improve_extracted_text_tutorial/improve_extracted_text.mp4';

  // Backward-compatible alias for older callers/tests that still use the
  // original config name.
  static String get improveExtractedTextTemplateMp4Url =>
      improveExtractedTextMp4AssetPath;
}

String buildPostExtractionCopyAllText(String extractedText) {
  final cleaned = extractedText.trim();
  if (cleaned.isEmpty) {
    return postExtractionHelperPrompt;
  }
  return '$postExtractionHelperPrompt\n\n$cleaned';
}

Future<bool> showPostExtractionContinueConfirmationDialog(
  BuildContext context,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        content: const Text(
          'Your quiz will be more reliable and accurate if you follow the instructions for improving the extracted text by using the prompt in any AI app. Do you still want to continue?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Continue Anyway'),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

class StudyUploadScreen extends StatefulWidget {
  const StudyUploadScreen({
    super.key,
    this.guidedMode = false,
    this.onGuidedGenerateComplete,
    this.onQuizCreated,
    this.internetCheckOverride,
    this.quizActionAccessOverride,
    this.forceCouponCheckBeforeQuizActionOverride = false,
  });

  final bool guidedMode;
  final Future<void> Function()? onGuidedGenerateComplete;
  final VoidCallback? onQuizCreated;
  final Future<QuizInternetConnectionStatus> Function()? internetCheckOverride;
  final Future<bool> Function(QuizAdAction action)? quizActionAccessOverride;
  final bool forceCouponCheckBeforeQuizActionOverride;

  @override
  State<StudyUploadScreen> createState() => _StudyUploadScreenState();
}

class _StudyUploadScreenState extends State<StudyUploadScreen>
    with WidgetsBindingObserver {
  static const _cardRadius = AppLayoutTokens.cardRadius;
  static const _buttonHeight = AppLayoutTokens.buttonHeight;
  static const int _defaultQuestionsPerSelectedType = 4;
  static const int _minimumQuestionsPerSelectedType = 1;
  static const int _maximumQuestionsPerSelectedType = 6;
  static const int _maximumTotalRequestedQuestions = 24;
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
  static const _activeCreationCouponSessionStateKey =
      ReferralCouponService.activeCreationCouponSessionStateKey;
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
    'png',
    'jpg',
    'jpeg',
  };
  static const Set<String> _ocrMergedDocumentExtensions = {
    'pdf',
    'doc',
    'docx',
    'docm',
    'gdoc',
    'ppt',
    'pptx',
    'pptm',
  };

  final _db = DatabaseHelper.instance;
  final _service = NoteToQuizService();
  final _sync = SyncQueueService.instance;
  final _referralCouponService = ReferralCouponService.instance;
  final _sourceFileQuizSetConfigService =
      const SourceFileQuizSetConfigService();
  final _titleController = TextEditingController();
  final _textController = TextEditingController();
  final _sourceFileSearchController = TextEditingController();
  final _extractedTextFocusNode = FocusNode();
  final _extractedTextFieldKey = GlobalKey();

  String _difficulty = 'exact';
  bool _exactMode = true;
  Set<QuizType> _selectedQuizTypes = <QuizType>{};
  final Map<QuizType, int> _quizTypeQuestionCounts = <QuizType, int>{};
  String? _selectedFilePath;
  String? _selectedSourceFileName;
  List<ExtractedImageModel> _extractedImages = const <ExtractedImageModel>[];
  List<StudyFileModel> _files = const [];
  Map<int, SourceFileQuizSetConfig> _sourceFileQuizSetConfigs =
      const <int, SourceFileQuizSetConfig>{};
  bool _isExtracting = false;
  bool _isGenerating = false;
  bool _isActionGateBusy = false;
  bool _isGenerateActionLocked = false;
  String? _activeGeneratingSourceFileName;
  String _setupStatus = 'Ready to upload and generate quiz questions.';
  int _couponBalance = 0;
  QuizGenerationAvailability? _generationAvailability;
  bool _creatingQuizFlow = false;
  int _createQuizStep = _createStepTitle;
  int _guidedStep = _guidedStepTitle;
  bool _guidedDifficultyChosen = true;
  bool _guidedCompleted = false;
  bool _aiOnlyMode = false;
  bool _titleInputReady = false;
  bool _sourceInputReady = false;
  String _sourceFileSearchQuery = '';
  String _lastAutoSuggestedTitle = '';
  QuizType? _focusedQuizTypeExample;
  VoidCallback? _refreshCreateQuizWizardUi;
  bool _allowImmediateCreateQuizWizardPop = false;
  bool _createQuizExitDialogOpen = false;
  bool _createQuizExitInProgress = false;
  bool _reconcilingCreationCouponSession = false;
  String? _activeCreationSessionId;
  Set<CouponConsumePurpose> _consumedCouponPurposesForActiveSession =
      <CouponConsumePurpose>{};
  final _createQuizWizardScrollController = ScrollController();

  bool get _isAiIntegrationLocked => !AppFeatureConfig.aiIntegrationUnlocked;
  bool get _areAiDifficultyModesLocked => _isAiIntegrationLocked;
  bool get _showAiIntegrationNotice => !_exactMode;
  bool get _isGenerateFlowBusy =>
      _isGenerating || _isActionGateBusy || _isGenerateActionLocked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _titleInputReady = _hasValidTitleInput(_titleController.text);
    _sourceInputReady = _hasUsableSourceText(_textController.text);
    _titleController.addListener(_handleTitleChanged);
    _textController.addListener(_handleNotesChanged);
    _extractedTextFocusNode.addListener(_handleExtractedTextFocusChanged);
    if (widget.guidedMode) {
      _selectedQuizTypes = <QuizType>{};
      _guidedDifficultyChosen = _exactMode;
      _setupStatus = 'Step 1: Add a study title.';
    }
    _initializeQuizTypeDefaults();
    _loadFiles();
    _refreshGenerationEnvironment();
    _couponBalance =
      _referralCouponService.currentSnapshot.couponBalance
        .clamp(0, 1 << 30)
        .toInt();
    _referralCouponService.snapshotListenable.addListener(
      _handleReferralSnapshotChanged,
    );
    unawaited(_restoreAndReconcileCreationCouponSession(source: 'screen_init'));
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
        final maxHeight = MediaQuery.of(dialogContext).size.height * 0.88;
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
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
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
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
                        crossAxisAlignment: CrossAxisAlignment.start,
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
                    AppAdaptiveButtonGroup(
                      children: [
                        OutlinedButton(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          child: const Text('Not Now'),
                        ),
                        FilledButton.icon(
                          onPressed: () async {
                            Navigator.of(dialogContext).pop();
                            await _shareApp();
                          },
                          icon: const Icon(Icons.share_rounded, size: 18),
                          label: const Text('Share App'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _shareApp() async {
    try {
      final sharedByReferral = await _referralCouponService.shareReferralLink();
      final shared = sharedByReferral || await AppShareService.shareApp();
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
    _referralCouponService.snapshotListenable.removeListener(
      _handleReferralSnapshotChanged,
    );
    _titleController.removeListener(_handleTitleChanged);
    _textController.removeListener(_handleNotesChanged);
    _extractedTextFocusNode.removeListener(_handleExtractedTextFocusChanged);
    _titleController.dispose();
    _textController.dispose();
    _sourceFileSearchController.dispose();
    _extractedTextFocusNode.dispose();
    _createQuizWizardScrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshGenerationEnvironment();
      unawaited(
        _restoreAndReconcileCreationCouponSession(source: 'app_resumed'),
      );
    }
  }

  void _handleReferralSnapshotChanged() {
    final nextBalance =
      _referralCouponService.currentSnapshot.couponBalance
        .clamp(0, 1 << 30)
        .toInt();
    if (!mounted || nextBalance == _couponBalance) {
      return;
    }
    setState(() {
      _couponBalance = nextBalance;
    });
  }

  @override
  void didChangeMetrics() {
    if (_extractedTextFocusNode.hasFocus) {
      _ensureExtractedTextFieldVisible();
      _notifyCreateQuizWizardUiChanged();
    }
  }

  void _handleTitleChanged() {
    _syncInputReadiness(notifyWizardUi: true);
  }

  void _handleNotesChanged() {
    _syncInputReadiness(notifyWizardUi: true);
  }

  void _notifyCreateQuizWizardUiChanged() {
    _refreshCreateQuizWizardUi?.call();
  }

  void _syncInputReadiness({bool notifyWizardUi = false}) {
    final nextTitleReady = _hasValidTitleInput(_titleController.text);
    final nextSourceReady = _hasUsableSourceText(_textController.text);
    final changed =
        nextTitleReady != _titleInputReady ||
        nextSourceReady != _sourceInputReady;

    if (changed) {
      if (!mounted) {
        _titleInputReady = nextTitleReady;
        _sourceInputReady = nextSourceReady;
      } else {
        setState(() {
          _titleInputReady = nextTitleReady;
          _sourceInputReady = nextSourceReady;
        });
      }
    }

    if (notifyWizardUi) {
      _notifyCreateQuizWizardUiChanged();
    }
  }

  Future<String> _ensureActiveCreationCouponSessionId() async {
    final existing = _activeCreationSessionId;
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }

    final created = _referralCouponService.createCreationSessionId();
    _activeCreationSessionId = created;
    _consumedCouponPurposesForActiveSession = <CouponConsumePurpose>{};
    await _persistActiveCreationCouponSessionState();
    return created;
  }

  Future<void> _persistActiveCreationCouponSessionState() async {
    final prefs = await SharedPreferences.getInstance();
    final sessionId = _activeCreationSessionId?.trim();
    if (sessionId == null || sessionId.isEmpty) {
      await prefs.remove(_activeCreationCouponSessionStateKey);
      return;
    }

    final payload = <String, Object?>{
      'sessionId': sessionId,
      'consumedPurposes': _consumedCouponPurposesForActiveSession
          .map((purpose) => purpose.apiValue)
          .toList(growable: false),
    };
    await prefs.setString(
      _activeCreationCouponSessionStateKey,
      jsonEncode(payload),
    );
  }

  Future<void> _clearActiveCreationCouponSessionState() async {
    _activeCreationSessionId = null;
    _consumedCouponPurposesForActiveSession = <CouponConsumePurpose>{};
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_activeCreationCouponSessionStateKey);
  }

  Future<void> _restoreAndReconcileCreationCouponSession({
    required String source,
  }) async {
    if (_reconcilingCreationCouponSession) {
      return;
    }

    _reconcilingCreationCouponSession = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_activeCreationCouponSessionStateKey)?.trim();
      if (raw == null || raw.isEmpty) {
        return;
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        await prefs.remove(_activeCreationCouponSessionStateKey);
        return;
      }

      final map = Map<String, dynamic>.from(decoded.cast<String, dynamic>());
      final restoredSessionId =
          (map['sessionId'] as String?)?.trim().toLowerCase();
      if (restoredSessionId == null || restoredSessionId.isEmpty) {
        await prefs.remove(_activeCreationCouponSessionStateKey);
        return;
      }

      final restoredPurposes = <CouponConsumePurpose>{};
      final rawPurposes = map['consumedPurposes'];
      if (rawPurposes is List) {
        for (final entry in rawPurposes) {
          final purpose = couponConsumePurposeFromApiValue('${entry ?? ''}');
          if (purpose != null) {
            restoredPurposes.add(purpose);
          }
        }
      }

      _activeCreationSessionId = restoredSessionId;
      _consumedCouponPurposesForActiveSession = restoredPurposes;

      if (_createQuizExitInProgress || _creatingQuizFlow) {
        return;
      }
      if (restoredPurposes.isEmpty) {
        await _clearActiveCreationCouponSessionState();
        return;
      }

      await _refundActiveCreationCouponSessionIfNeeded(
        source: source,
        reason: 'quiz_creation_abandoned',
      );
    } catch (_) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_activeCreationCouponSessionStateKey);
    } finally {
      _reconcilingCreationCouponSession = false;
    }
  }

  Future<void> _refundActiveCreationCouponSessionIfNeeded({
    required String source,
    String reason = 'quiz_creation_abandoned',
  }) async {
    final creationSessionId = _activeCreationSessionId;
    if (creationSessionId == null || creationSessionId.isEmpty) {
      await _clearActiveCreationCouponSessionState();
      return;
    }

    final purposes = _consumedCouponPurposesForActiveSession.toList(
      growable: false,
    );
    if (purposes.isEmpty) {
      await _clearActiveCreationCouponSessionState();
      return;
    }

    for (final purpose in purposes) {
      await _referralCouponService.refundCreationCoupon(
        purpose: purpose,
        creationSessionId: creationSessionId,
        reason: reason,
      );
    }

    await OperationalEventService.logEvent(
      'coupon_refund_requested',
      fields: {
        'source': source,
        'creationSessionId': creationSessionId,
        'consumedPurposes': purposes.map((e) => e.apiValue).toList(),
        'timestamp': DateTime.now().toIso8601String(),
      },
    );

    await _clearActiveCreationCouponSessionState();
  }

  Future<void> _completeActiveCreationCouponSessionIfNeeded({
    required String source,
    String reason = 'quiz_creation_completed',
  }) async {
    final creationSessionId = _activeCreationSessionId;
    if (creationSessionId == null || creationSessionId.isEmpty) {
      await _clearActiveCreationCouponSessionState();
      return;
    }

    final purposes = _consumedCouponPurposesForActiveSession.toList(
      growable: false,
    );
    if (purposes.isEmpty) {
      await _clearActiveCreationCouponSessionState();
      return;
    }

    for (final purpose in purposes) {
      await _referralCouponService.completeCreationCoupon(
        purpose: purpose,
        creationSessionId: creationSessionId,
        reason: reason,
      );
    }

    await OperationalEventService.logEvent(
      'coupon_creation_completed',
      fields: {
        'source': source,
        'creationSessionId': creationSessionId,
        'consumedPurposes': purposes.map((e) => e.apiValue).toList(),
        'timestamp': DateTime.now().toIso8601String(),
      },
    );

    await _clearActiveCreationCouponSessionState();
  }

  void _ensureTitleFromSelectedFile() {
    if (_titleController.text.trim().isNotEmpty) {
      return;
    }
    final suggested = _suggestedTitleFromSelectedSource();
    if (suggested.isEmpty) {
      return;
    }
    _lastAutoSuggestedTitle = suggested;
    _titleController.text = suggested;
    _syncInputReadiness(notifyWizardUi: true);
  }

  String _resolvedTitleForSelectedSource(String suggestedTitle) {
    final nextTitle = resolveStudyTitleAfterSourceSelection(
      currentTitle: _titleController.text,
      suggestedTitle: suggestedTitle,
      previousAutoSuggestedTitle: _lastAutoSuggestedTitle,
    );

    if (suggestedTitle.trim().isNotEmpty &&
        nextTitle.toLowerCase() == suggestedTitle.trim().toLowerCase()) {
      _lastAutoSuggestedTitle = suggestedTitle.trim();
    }

    return nextTitle;
  }

  String? _selectedSourceDisplayName() {
    final explicit = _extractFileName(_selectedSourceFileName)?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }

    final fromPath = _extractFileName(_selectedFilePath)?.trim();
    if (fromPath != null && fromPath.isNotEmpty) {
      return fromPath;
    }

    return null;
  }

  String _suggestedTitleFromSelectedSource() {
    final selectedSourceName = _selectedSourceDisplayName();
    if (selectedSourceName == null || selectedSourceName.isEmpty) {
      return '';
    }
    return suggestedStudyFileTitle(selectedSourceName);
  }

  void _handleExtractedTextFocusChanged() {
    _notifyCreateQuizWizardUiChanged();
    if (!_extractedTextFocusNode.hasFocus) {
      return;
    }
    _ensureExtractedTextFieldVisible();
  }

  void _ensureExtractedTextFieldVisible() {
    if (!mounted) {
      return;
    }

    void ensureVisible() {
      if (!mounted || !_extractedTextFocusNode.hasFocus) {
        return;
      }
      final targetContext = _extractedTextFieldKey.currentContext;
      if (targetContext == null) {
        return;
      }
      Scrollable.ensureVisible(
        targetContext,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        alignment: 0.08,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => ensureVisible());
    Future<void>.delayed(const Duration(milliseconds: 140), ensureVisible);
    Future<void>.delayed(const Duration(milliseconds: 280), ensureVisible);
    Future<void>.delayed(const Duration(milliseconds: 420), ensureVisible);
  }

  int _countForQuizType(QuizType type) {
    final stored = _quizTypeQuestionCounts[type];
    if (stored == null || stored < 1) {
      return _defaultQuestionsPerSelectedType;
    }
    return stored.clamp(1, 100).toInt();
  }

  int _countNonEmptySourceLines(String sourceText) {
    return sourceText
        .split(RegExp(r'\r\n?|\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .length;
  }

  Map<QuizType, int> _buildRequestedTypeCountsFromCurrentState({
    required Set<QuizType> selectedQuizTypes,
    required String sourceText,
  }) {
    if (selectedQuizTypes.isEmpty) {
      return const <QuizType, int>{};
    }

    final orderedTypes = studyQuizTypes()
        .where(selectedQuizTypes.contains)
        .toList(growable: false);
    final rawRequestedCounts = <QuizType, int>{
      for (final type in orderedTypes) type: _countForQuizType(type),
    };

    final desiredTotal = rawRequestedCounts.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    final nonEmptyLines = _countNonEmptySourceLines(sourceText);
    final normalizedLineCount = nonEmptyLines <= 0
        ? orderedTypes.length
        : nonEmptyLines;
    final lineBasedCap = math.max(
      orderedTypes.length,
      math.min(_maximumTotalRequestedQuestions, normalizedLineCount * 2),
    );
    final cappedTotal = desiredTotal
        .clamp(orderedTypes.length, lineBasedCap)
        .toInt();

    final perTypeCaps = <QuizType, int>{
      for (final type in orderedTypes)
        type: rawRequestedCounts[type]!
            .clamp(
              _minimumQuestionsPerSelectedType,
              _maximumQuestionsPerSelectedType,
            )
            .toInt(),
    };

    final allocated = <QuizType, int>{
      for (final type in orderedTypes) type: _minimumQuestionsPerSelectedType,
    };

    var remaining = cappedTotal - orderedTypes.length;
    while (remaining > 0) {
      var allocatedInPass = false;
      for (final type in orderedTypes) {
        if (remaining <= 0) {
          break;
        }
        final current = allocated[type]!;
        final cap = perTypeCaps[type]!;
        if (current >= cap) {
          continue;
        }
        allocated[type] = current + 1;
        remaining -= 1;
        allocatedInPass = true;
      }
      if (!allocatedInPass) {
        break;
      }
    }

    return allocated;
  }

  _GenerationRequestSnapshot? _resolveGenerationRequestSnapshot({
    required bool showValidationFeedback,
    bool postAdValidation = false,
  }) {
    final title = _titleController.text.trim();
    final text = _textController.text;
    if (!_hasValidTitleInput(title) || !_hasUsableSourceText(text)) {
      if (showValidationFeedback && mounted) {
        ModernToast.show(
          context,
          message: postAdValidation
              ? 'Quiz setup changed while the ad was open. Add a valid title and usable source text, then try again.'
              : 'Add a valid title and usable source text first.',
          type: ToastType.warning,
        );
      }
      return null;
    }

    var requestedQuizTypes = _selectedQuizTypes
        .where((type) => _countForQuizType(type) > 0)
        .toSet();
    if (requestedQuizTypes.isEmpty && _selectedQuizTypes.isNotEmpty) {
      requestedQuizTypes = Set<QuizType>.from(_selectedQuizTypes);
    }
    if (requestedQuizTypes.isEmpty) {
      if (showValidationFeedback && mounted) {
        ModernToast.show(
          context,
          message: postAdValidation
              ? 'Quiz type selection changed while the ad was open. Select at least one quiz type and try again.'
              : 'Select at least one quiz type.',
          type: ToastType.warning,
        );
      }
      return null;
    }

    final requestedTypeCounts = _buildRequestedTypeCountsFromCurrentState(
      selectedQuizTypes: requestedQuizTypes,
      sourceText: text,
    );
    if (requestedTypeCounts.isEmpty) {
      if (showValidationFeedback && mounted) {
        ModernToast.show(
          context,
          message:
              'We could not determine quiz counts from the current selection. Please reselect your quiz types and try again.',
          type: ToastType.warning,
        );
      }
      return null;
    }

    final generatedSourceFile = _resolveGeneratedSourceFileName(title: title);
    final generatedSourceType = _resolveGeneratedSourceFileType(
      sourceFileName: generatedSourceFile,
    );

    return _GenerationRequestSnapshot(
      title: title,
      sourceText: text,
      requestedQuizTypes: requestedQuizTypes,
      requestedTypeCounts: requestedTypeCounts,
      generatedSourceFile: generatedSourceFile,
      generatedSourceType: generatedSourceType,
    );
  }

  bool get _hasSelectedQuizItemCount =>
      _selectedQuizTypes.any((type) => _countForQuizType(type) > 0);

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

  Future<QuizInternetConnectionStatus> _runCreateQuizInternetCheck() async {
    final override = widget.internetCheckOverride;
    if (override != null) {
      return override();
    }
    return QuizGenerationModeService.checkInternetConnection();
  }

  Future<bool> _showCreateQuizInternetRequiredDialog({
    required bool checkFailed,
  }) async {
    if (!mounted) {
      return false;
    }

    final theme = Theme.of(context);
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final maxHeight = MediaQuery.of(dialogContext).size.height * 0.82;
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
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
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 52,
                          width: 52,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Icon(
                            checkFailed
                                ? Icons.wifi_find_rounded
                                : Icons.wifi_off_rounded,
                            color: theme.colorScheme.error,
                            size: 26,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            checkFailed
                                ? 'Connection check unavailable'
                                : 'Internet required',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      checkFailed
                          ? "We couldn't verify your internet connection right now. Please check your connection and try again. You can still review your saved quizzes and notes offline."
                          : 'Internet connection is required to create a new quiz. You can still review your saved quizzes and notes offline.',
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Try reconnecting, then tap Retry.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 22),
                    AppAdaptiveButtonGroup(
                      children: [
                        OutlinedButton(
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(false),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, _buttonHeight),
                          ),
                          child: const Text('Close'),
                        ),
                        FilledButton.icon(
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(true),
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Retry'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, _buttonHeight),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    return result ?? false;
  }

  Future<bool> _ensureInternetForCreateQuiz() async {
    while (mounted) {
      final connectionStatus = await _runCreateQuizInternetCheck();
      if (connectionStatus.isOnline) {
        return true;
      }

      final retry = await _showCreateQuizInternetRequiredDialog(
        checkFailed: connectionStatus.checkFailed,
      );
      if (!retry) {
        return false;
      }
    }
    return false;
  }

  Future<bool> _requestQuizActionAccess(QuizAdAction action) async {
    final override = widget.quizActionAccessOverride;
    if (override != null && !widget.forceCouponCheckBeforeQuizActionOverride) {
      return override(action);
    }
    return _requireQuizActionAccess(
      action,
      adAccessOverride: override,
    );
  }

  Future<void> _copyPostExtractionText(
    String text, {
    required String successMessage,
  }) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) {
        return;
      }
      ModernToast.show(
        context,
        message: successMessage,
        type: ToastType.success,
        duration: const Duration(milliseconds: 2200),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      ModernToast.show(
        context,
        message: 'Could not copy the text right now. Please try again.',
        type: ToastType.error,
        duration: const Duration(milliseconds: 2600),
      );
    }
  }

  Future<void> _showPostExtractionHelperDialog(String extractedText) async {
    if (!mounted) {
      return;
    }

    final cleaned = extractedText.trim();
    if (cleaned.isEmpty) {
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return PostExtractionHelperDialog(
          onContinue: () {
            unawaited(_handlePostExtractionContinue(dialogContext));
          },
          onCopyPromptOnly: () => _copyPostExtractionText(
            postExtractionHelperPrompt,
            successMessage: 'Suggested prompt copied.',
          ),
          onCopyAll: () => _copyPostExtractionText(
            buildPostExtractionCopyAllText(cleaned),
            successMessage: 'Prompt and extracted text copied.',
          ),
        );
      },
    );
  }

  Future<void> _handlePostExtractionContinue(BuildContext dialogContext) async {
    final shouldContinue = await showPostExtractionContinueConfirmationDialog(
      dialogContext,
    );
    if (!shouldContinue || !mounted) {
      return;
    }
    Navigator.of(dialogContext).pop();
  }

  void _schedulePostExtractionHelperDialog(String extractedText) {
    final cleaned = extractedText.trim();
    if (!mounted || cleaned.isEmpty) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _showPostExtractionHelperDialog(cleaned);
    });
  }

  void _handleInteractiveInputChanged({VoidCallback? onUiChanged}) {
    _syncInputReadiness(notifyWizardUi: true);
    onUiChanged?.call();
  }

  bool _isCurrentGuidedStepReady() {
    final hasTitle = _hasValidTitleInput(_titleController.text);
    final hasSource = _hasUsableSourceText(_textController.text);
    switch (_guidedStep) {
      case _guidedStepTitle:
        return hasTitle;
      case _guidedStepDifficulty:
        return _guidedDifficultyChosen;
      case _guidedStepQuizType:
        return _selectedQuizTypes.isNotEmpty;
      case _guidedStepContent:
        return hasSource;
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

  Future<void> _showPostCreationNextStepDialog({
    required bool guidedMode,
  }) async {
    if (!mounted) {
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (context) {
        final nextStepMessage = guidedMode
            ? 'Next, go to Home, open Locked Apps, pick an app, assign this quiz set, and save protection settings.'
            : 'Next, go to Home and open Locked apps to assign this quiz set an app. You can also return to Home screen to start a practice quiz.';
        return AlertDialog(
          title: const Text('Quiz created successfully.'),
          content: Text(nextStepMessage),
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

  Future<void> _handleDifficultyChipTap(
    String difficulty,
    bool exactMode, {
    VoidCallback? onUpdated,
  }) async {
    if (!exactMode && _areAiDifficultyModesLocked) {
      await _showLockedDifficultyDialog();
      return;
    }
    await _handleDifficultySelected(
      difficulty,
      exactMode,
      onUpdated: onUpdated,
    );
  }

  Future<void> _handleDifficultySelected(
    String difficulty,
    bool exactMode, {
    VoidCallback? onUpdated,
  }) async {
    if (!mounted) {
      return;
    }

    final shouldDisableAiOnlyMode = exactMode && _aiOnlyMode;
    setState(() {
      _difficulty = difficulty;
      _exactMode = exactMode;
      if (shouldDisableAiOnlyMode) {
        _aiOnlyMode = false;
      }
      if (widget.guidedMode) {
        _guidedDifficultyChosen = true;
      }
    });
    _refreshGuidedStep();
    onUpdated?.call();
    if (shouldDisableAiOnlyMode) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_aiOnlyModeKey, false);
    }
  }

  Future<void> _showLockedDifficultyDialog() async {
    if (!mounted) {
      return;
    }

    final theme = Theme.of(context);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 8),
          contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          title: Row(
            children: [
              Container(
                height: 40,
                width: 40,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  Icons.lock_rounded,
                  color: theme.colorScheme.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'AI Integration locked',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            AppFeatureConfig.aiIntegrationNoticeMessage,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Not now'),
            ),
            FilledButton.icon(
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                final shared = await AppShareService.shareApp();
                if (!mounted || shared) {
                  return;
                }
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Sharing is unavailable on this device right now.',
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.share_rounded),
              label: const Text('Share App'),
            ),
          ],
        );
      },
    );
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
    if (_sourceInputReady) {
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

  Future<void> _loadFiles({bool preserveOptimisticPlaceholders = true}) async {
    final files = await _db.getStudyFiles();
    if (!mounted) {
      return;
    }

    final mergedFiles = preserveOptimisticPlaceholders
        ? _mergeOptimisticGeneratedFiles(
            freshFiles: files,
            currentFiles: _files,
          )
        : files;

    setState(() {
      _files = mergedFiles;
    });

    final configs = await _sourceFileQuizSetConfigService.loadForFiles(files);
    if (!mounted) {
      return;
    }

    setState(() {
      _sourceFileQuizSetConfigs = configs;
    });
  }

  List<StudyFileModel> _mergeOptimisticGeneratedFiles({
    required List<StudyFileModel> freshFiles,
    required List<StudyFileModel> currentFiles,
  }) {
    final freshByName = <String, StudyFileModel>{};
    for (final file in freshFiles) {
      final key = file.fileName.trim().toLowerCase();
      if (key.isEmpty || freshByName.containsKey(key)) {
        continue;
      }
      freshByName[key] = file;
    }

    final optimisticOnly = <StudyFileModel>[];
    for (final file in currentFiles) {
      final key = file.fileName.trim().toLowerCase();
      if (key.isEmpty) {
        continue;
      }
      final isOptimistic = file.id == null;
      if (!isOptimistic || freshByName.containsKey(key)) {
        continue;
      }
      optimisticOnly.add(file);
    }

    optimisticOnly.sort(
      (left, right) => right.createdAt.compareTo(left.createdAt),
    );

    final merged = <StudyFileModel>[...optimisticOnly, ...freshFiles];
    final seen = <String>{};
    final deduplicated = <StudyFileModel>[];

    for (final file in merged) {
      final key = file.fileName.trim().toLowerCase();
      if (key.isEmpty) {
        deduplicated.add(file);
        continue;
      }
      if (seen.add(key)) {
        deduplicated.add(file);
      }
    }

    return deduplicated;
  }

  Future<void> _saveGeneratedSourceFileQuizSetConfig({
    required String sourceFileName,
    required String difficulty,
    required Set<QuizType> requestedQuizTypes,
    required Map<QuizType, int> requestedTypeCounts,
  }) async {
    final files = await _db.getStudyFiles();
    final file = files.firstWhere(
      (entry) =>
          entry.fileName.trim().toLowerCase() ==
          sourceFileName.trim().toLowerCase(),
      orElse: () => StudyFileModel(
        fileName: '',
        fileType: '',
        extractedText: '',
        createdAt: DateTime.now(),
      ),
    );
    if ((file.id == null) || file.fileName.trim().isEmpty) {
      return;
    }

    final questions = await _db.getQuestionsBySourceFile(file.fileName);
    final normalizedTypes = requestedQuizTypes.isEmpty
        ? questions.map(inferQuizType).toSet()
        : requestedQuizTypes;
    final normalizedCounts = _sourceFileQuizSetConfigService
        .normalizeQuestionCountByType(
          quizTypes: normalizedTypes,
          rawCounts: requestedTypeCounts,
          questions: questions,
        );

    await _sourceFileQuizSetConfigService.saveForFile(
      file,
      SourceFileQuizSetConfig(
        difficulty: difficulty,
        quizTypes: normalizedTypes,
        questionCountByType: normalizedCounts,
      ),
    );
  }

  SourceFileQuizSetConfig? _configForFile(StudyFileModel file) {
    final fileId = file.id;
    if (fileId == null) {
      return null;
    }
    return _sourceFileQuizSetConfigs[fileId];
  }

  String _sourceFileQuizSetSubtitle(StudyFileModel file) {
    final imageCount = file.extractedImages.length;
    final imageLabel = ' • $imageCount image${imageCount == 1 ? '' : 's'}';
    final config = _configForFile(file);
    if (config == null) {
      return 'Type: ${file.fileType}$imageLabel';
    }
    final difficultyLabel = _sourceFileQuizSetConfigService.difficultyLabel(
      config.difficulty,
    );
    final typeCount = config.quizTypes.length;
    final questionCount = config.totalQuestionCount;
    return 'Type: ${file.fileType} • $difficultyLabel • $typeCount type${typeCount == 1 ? '' : 's'} • $questionCount question${questionCount == 1 ? '' : 's'}$imageLabel';
  }

  String get _normalizedSourceFileSearchQuery =>
      _sourceFileSearchQuery.trim().toLowerCase();

  List<StudyFileModel> get _filteredSourceFiles {
    final query = _normalizedSourceFileSearchQuery;
    if (query.isEmpty) {
      return _files;
    }
    return _files
        .where((file) => _sourceFileSearchHaystack(file).contains(query))
        .toList(growable: false);
  }

  String _sourceFileSearchHaystack(StudyFileModel file) {
    final config = _configForFile(file);
    final suggestedTitle = suggestedStudyFileTitle(file.fileName);
    final subtitle = _sourceFileQuizSetSubtitle(file);
    final difficultyLabel = config == null
        ? ''
        : _sourceFileQuizSetConfigService.difficultyLabel(config.difficulty);
    final quizTypeLabels = config == null
        ? ''
        : config.quizTypes.map((type) => type.label).join(' ');
    final firstExtractedLine = file.extractedText
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');

    return <String>[
      file.fileName,
      suggestedTitle,
      file.fileType,
      subtitle,
      difficultyLabel,
      quizTypeLabels,
      firstExtractedLine,
    ].where((value) => value.trim().isNotEmpty).join(' ').toLowerCase();
  }

  void _handleSourceFileSearchChanged(String value) {
    if (_sourceFileSearchQuery == value) {
      return;
    }
    if (!mounted) {
      _sourceFileSearchQuery = value;
      return;
    }
    setState(() {
      _sourceFileSearchQuery = value;
    });
  }

  void _clearSourceFileSearch() {
    if (_sourceFileSearchController.text.isEmpty &&
        _sourceFileSearchQuery.isEmpty) {
      return;
    }
    _sourceFileSearchController.clear();
    _handleSourceFileSearchChanged('');
  }

  String _formatCreatedDateShort(DateTime value) {
    const months = <String>[
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final safeMonth = value.month < 1
        ? 1
        : (value.month > 12 ? 12 : value.month);
    final month = months[safeMonth - 1];
    final day = value.day.toString().padLeft(2, '0');
    return '$month $day, ${value.year}';
  }

  Widget _buildSourceFileQuizSetTile(StudyFileModel file) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final suggestedTitle = suggestedStudyFileTitle(file.fileName);
    final hasSuggestedTitle =
        suggestedTitle.isNotEmpty &&
        suggestedTitle.toLowerCase() != file.fileName.toLowerCase();
    final subtitle = _sourceFileQuizSetSubtitle(file);

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_cardRadius),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: InkWell(
        onTap: () => _openQuizSetManager(file),
        borderRadius: BorderRadius.circular(_cardRadius),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.62),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.description_outlined,
                      color: scheme.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          file.fileName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (hasSuggestedTitle) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Study title: $suggestedTitle',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.35,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Created ${_formatCreatedDateShort(file.createdAt)}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.9,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: 'Manage quiz set',
                      child: OutlinedButton.icon(
                        onPressed: () => _openQuizSetManager(file),
                        icon: const Icon(Icons.tune_rounded, size: 18),
                        label: const Text('Manage'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 40),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Remove source quiz set',
                    onPressed: () => _deleteSourceFileQuizSet(file),
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSourceFileQuizSetsList(ThemeData theme, double listHeight) {
    final filteredFiles = _filteredSourceFiles;
    final hasQuery = _normalizedSourceFileSearchQuery.isNotEmpty;
    final hasAnyFiles = _files.isNotEmpty;
    final totalFiles = _files.length;
    final visibleFiles = filteredFiles.length;
    final resultsLabel = hasQuery
        ? 'Showing $visibleFiles of $totalFiles quiz set${totalFiles == 1 ? '' : 's'}'
        : 'Showing $visibleFiles quiz set${visibleFiles == 1 ? '' : 's'}';

    return AppSectionCard(
      accentColor: theme.colorScheme.primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            eyebrow: 'Saved quiz banks',
            title: 'Source file quiz sets',
            description: 'Open and manage saved quiz sets.',
            icon: Icons.folder_copy_rounded,
            accentColor: theme.colorScheme.primary,
            trailing: AppMetricPill(
              label: 'Files',
              value: '${_files.length}',
              accentColor: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Material(
              color: Colors.transparent,
              child: TextField(
                key: const ValueKey<String>('source-file-search-input'),
                controller: _sourceFileSearchController,
                onChanged: _handleSourceFileSearchChanged,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search saved quiz sets',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: hasQuery
                      ? IconButton(
                          tooltip: 'Clear search',
                          onPressed: _clearSourceFileSearch,
                          icon: const Icon(Icons.close_rounded),
                        )
                      : null,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            resultsLabel,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          if (!hasAnyFiles)
            const AppEmptyStateCard(
              icon: Icons.upload_file_rounded,
              title: 'No source files yet',
              message: 'Create a quiz set to build your study library.',
            )
          else if (filteredFiles.isEmpty)
            const AppEmptyStateCard(
              icon: Icons.search_off_rounded,
              title: 'No matching quiz sets',
              message:
                  'Try another file name, study title, or quiz set keyword.',
            )
          else
            SizedBox(
              height: listHeight,
              child: ListView.separated(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: filteredFiles.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final file = filteredFiles[index];
                  return _buildSourceFileQuizSetTile(file);
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _refreshGenerationEnvironment() async {
    if (widget.quizActionAccessOverride == null) {
      unawaited(
        QuizActionAdService.primeAdIfNeeded().catchError((error, stackTrace) {
          return _logUnexpectedGenerationFailure(
            stage: 'refresh_environment_prime_ad',
            error: error,
            stackTrace: stackTrace is StackTrace
                ? stackTrace
                : StackTrace.current,
          );
        }),
      );
    }

    QuizGenerationAvailability availability;
    try {
      availability = await QuizGenerationModeService.resolve();
    } catch (error, stackTrace) {
      await _logUnexpectedGenerationFailure(
        stage: 'refresh_environment_mode_resolve',
        error: error,
        stackTrace: stackTrace,
      );
      availability =
          _generationAvailability ??
          const QuizGenerationAvailability(
            isOnline: false,
            aiAvailable: false,
            mode: QuizGenerationMode.offlineExtraction,
            statusLabel: 'Smart offline engine',
            statusMessage:
                'Offline mode is active. Quiz generation stays local and source-based.',
            usesOfflineExtraction: true,
          );
    }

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
      _aiOnlyMode = effectiveAiOnlyMode;
    });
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
      await _sourceFileQuizSetConfigService.removeForFile(file);
      await _loadFiles();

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

  void _resetCreateWizardScrollPosition() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_createQuizWizardScrollController.hasClients) {
        return;
      }
      if (_createQuizWizardScrollController.offset <= 0) {
        return;
      }
      _createQuizWizardScrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  String _ocrDiagnosticsStatusSuffix(Map<String, Object?> diagnostics) {
    if (diagnostics.isEmpty) {
      return '';
    }

    final processed = (diagnostics['images_processed'] as num?)?.toInt() ?? 0;
    final usable =
        (diagnostics['images_with_usable_ocr'] as num?)?.toInt() ?? 0;
    final rejected =
        (diagnostics['images_rejected_noisy'] as num?)?.toInt() ?? 0;
    final averageQuality =
        (diagnostics['average_accepted_quality_score'] as num?)?.toDouble() ??
        0.0;

    if (processed <= 0 && usable <= 0 && rejected <= 0) {
      return '';
    }

    final qualityLabel = averageQuality > 0
        ? ' Average OCR quality ${averageQuality.toStringAsFixed(2)}.'
        : '';
    return ' OCR checked: $processed image${processed == 1 ? '' : 's'}, accepted $usable, rejected $rejected.$qualityLabel';
  }

  String _buildExtractionHintMessage(String fileNameOrPath) {
    final fileName = _extractFileName(fileNameOrPath) ?? fileNameOrPath;
    final ext = _extractExtension(fileName).toLowerCase();
    if (ext == 'png' || ext == 'jpg' || ext == 'jpeg') {
      return 'Could not read useful text from $fileName. Use a clearer image or higher-contrast screenshot and try again.';
    }
    if (ext == 'pdf') {
      return 'Could not read useful text from $fileName. If it is image-based, try a clearer scan and retry.';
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

  CouponConsumePurpose _couponPurposeForAction(QuizAdAction action) {
    switch (action) {
      case QuizAdAction.createQuiz:
        return CouponConsumePurpose.createQuizStep1;
      case QuizAdAction.generateQuiz:
        return CouponConsumePurpose.generateQuizStep4;
    }
  }

  String? _quizDraftIdForCouponAction(QuizAdAction action) {
    final title = _titleController.text.trim();
    if (title.isNotEmpty) {
      return title;
    }
    if (action == QuizAdAction.generateQuiz) {
      final sourceName = _selectedSourceFileName?.trim();
      if (sourceName != null && sourceName.isNotEmpty) {
        return sourceName;
      }
    }
    return null;
  }

  Future<bool> _requireQuizActionAccess(
    QuizAdAction action, {
    Future<bool> Function(QuizAdAction action)? adAccessOverride,
  }) async {
    if (_isActionGateBusy) {
      return false;
    }

    setState(() {
      _isActionGateBusy = true;
      _setupStatus = action.statusMessage;
    });

    try {
      final creationSessionId = await _ensureActiveCreationCouponSessionId();
      final purpose = _couponPurposeForAction(action);
      final couponResult = await _referralCouponService.consumeCoupon(
        purpose: purpose,
        quizDraftId: _quizDraftIdForCouponAction(action),
        creationSessionId: creationSessionId,
      );
      if (!mounted) {
        return couponResult.consumed;
      }

      if (couponResult.consumed) {
        _consumedCouponPurposesForActiveSession.add(purpose);
        await _persistActiveCreationCouponSessionState();
        setState(() {
          _couponBalance = couponResult.remainingBalance;
          _setupStatus = action == QuizAdAction.createQuiz
              ? 'Create Quiz unlocked with 1 coupon.'
              : 'Generate Quiz unlocked with 1 coupon.';
        });
        ModernToast.show(
          context,
          message: _setupStatus,
          type: ToastType.success,
          duration: const Duration(milliseconds: 2200),
        );
        await _refreshGenerationEnvironment();
        return true;
      }

      final QuizAdGateResult result;
      if (adAccessOverride != null) {
        final granted = await adAccessOverride(action);
        result = QuizAdGateResult(
          granted: granted,
          usedFallback: false,
          message: granted
              ? '${action.label} access granted.'
              : '${action.label} access denied.',
          completedAds: granted ? 1 : 0,
          requiredAds: 1,
        );
      } else {
        result = await QuizActionAdService.requireAccess(
          context,
          action: action,
        );
      }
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
      }
      return result.granted;
    } finally {
      if (mounted) {
        setState(() => _isActionGateBusy = false);
      }
    }
  }

  Widget _buildExtractedImagesCard(ThemeData theme) {
    final colorScheme = theme.colorScheme;
    final images = _extractedImages
        .where((image) => image.path.trim().isNotEmpty)
        .toList(growable: false);
    final imageCount = images.length;

    return AppSectionCard(
      accentColor: colorScheme.tertiary,
      backgroundColor: Color.alphaBlend(
        colorScheme.tertiary.withValues(alpha: 0.05),
        colorScheme.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            eyebrow: 'Media',
            title: 'Extracted images',
            description: imageCount > 0
                ? '$imageCount embedded image${imageCount == 1 ? '' : 's'} linked to this source file.'
                : 'No embedded images were detected in this file yet.',
            icon: imageCount > 0
                ? Icons.collections_outlined
                : Icons.image_not_supported_outlined,
            accentColor: colorScheme.tertiary,
          ),
          const SizedBox(height: 10),
          if (images.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.filter_none_outlined,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'This upload has no embedded images. Text extraction still works normally.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            )
          else
            SizedBox(
              height: 146,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: images.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final image = images[index];
                  final imageFile = File(image.path);
                  final hasFile = imageFile.existsSync();
                  final dimensions =
                      (image.width != null && image.height != null)
                      ? '${image.width} x ${image.height}'
                      : 'Size unavailable';
                  return InkWell(
                    onTap: hasFile
                        ? () => _openExtractedImagePreview(
                            image: image,
                            index: index,
                            total: images.length,
                          )
                        : null,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 156,
                      decoration: BoxDecoration(
                        color: colorScheme.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: colorScheme.outlineVariant),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(14),
                              ),
                              child: hasFile
                                  ? Image.file(
                                      imageFile,
                                      fit: BoxFit.cover,
                                      errorBuilder:
                                          (context, error, stackTrace) =>
                                              _buildBrokenImagePlaceholder(
                                                colorScheme,
                                              ),
                                    )
                                  : _buildBrokenImagePlaceholder(colorScheme),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Image ${index + 1}',
                                  style: theme.textTheme.labelMedium,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  dimensions,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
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
      ),
    );
  }

  Future<void> _openExtractedImagePreview({
    required ExtractedImageModel image,
    required int index,
    required int total,
  }) async {
    if (!mounted) {
      return;
    }

    final imagePath = image.path.trim();
    if (imagePath.isEmpty) {
      return;
    }

    final imageFile = File(imagePath);
    if (!imageFile.existsSync()) {
      ModernToast.show(
        context,
        message: 'This extracted image is no longer available on this device.',
        type: ToastType.warning,
        duration: const Duration(milliseconds: 2200),
      );
      return;
    }

    final theme = Theme.of(context);
    final sizeLabel = (image.width != null && image.height != null)
        ? '${image.width} x ${image.height}'
        : 'Size unavailable';
    final typeLabel = (image.mimeType?.trim().isNotEmpty ?? false)
        ? image.mimeType!.trim()
        : 'Image';

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final media = MediaQuery.of(dialogContext);
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 620,
              maxHeight: media.size.height * 0.9,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Extracted image ${index + 1} of $total',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        icon: const Icon(Icons.close_rounded),
                        tooltip: 'Close',
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Container(
                    color: theme.colorScheme.surfaceContainerLowest,
                    padding: const EdgeInsets.all(12),
                    child: InteractiveViewer(
                      minScale: 0.8,
                      maxScale: 4.0,
                      child: Center(
                        child: Image.file(
                          imageFile,
                          fit: BoxFit.contain,
                          errorBuilder: (context, error, stackTrace) =>
                              _buildBrokenImagePlaceholder(theme.colorScheme),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  child: Text(
                    '$sizeLabel • $typeLabel',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBrokenImagePlaceholder(ColorScheme colorScheme) {
    return Container(
      color: colorScheme.surfaceContainerLow,
      alignment: Alignment.center,
      child: Icon(
        Icons.broken_image_outlined,
        color: colorScheme.onSurfaceVariant,
      ),
    );
  }

  Widget _buildCouponBalanceHint(
    ThemeData theme, {
    required String actionContextLabel,
  }) {
    if (!_referralCouponService.isAvailable) {
      return const SizedBox.shrink();
    }
    final plural = _couponBalance == 1 ? '' : 's';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.local_offer_outlined,
            size: 18,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Coupons: $_couponBalance coupon$plural. Coupons auto-apply before ads for $actionContextLabel.',
              style: theme.textTheme.bodySmall?.copyWith(height: 1.25),
            ),
          ),
        ],
      ),
    );
  }

  String _generateButtonLabel() {
    if (_isGenerating) {
      return 'Generating...';
    }
    if (_isGenerateActionLocked || _isActionGateBusy) {
      return 'Preparing ad...';
    }
    return 'Watch ad to generate';
  }

  Future<void> _pickFile() async {
    setState(() {
      _isExtracting = true;
      _extractedImages = const <ExtractedImageModel>[];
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
      final isOcrMergedDocumentUpload = _isOcrMergedDocumentUploadExtension(
        extension,
      );
      if (extension.isNotEmpty &&
          !_supportedUploadExtensions.contains(extension)) {
        if (!mounted) {
          return;
        }
        setState(() {
          _isExtracting = false;
          _setupStatus =
              'Unsupported file. Use PDF, Word, PowerPoint, PNG/JPG, TXT, or Markdown.';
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
      final extractionDiagnostics =
          FileTextExtractionService.lastExtractionDiagnostics;
      final ocrStatusSuffix = _ocrDiagnosticsStatusSuffix(
        extractionDiagnostics,
      );
      var extractedImages = const <ExtractedImageModel>[];
      if (!isOcrMergedDocumentUpload) {
        if (mounted) {
          setState(
            () => _setupStatus = 'Extracting embedded images from file...',
          );
        }
        extractedImages = await FileTextExtractionService.extractImagesFromFile(
          filePath,
          fileNameHint: fileNameHint,
          sourceFileName: fileNameHint,
        );
      }
      if (!mounted) {
        return;
      }

      if (extracted.trim().isEmpty && extractedImages.isEmpty) {
        final hintMessage = _buildExtractionHintMessage(fileNameHint);
        final nextTitle = _resolvedTitleForSelectedSource(
          suggestedStudyFileTitle(fileNameHint),
        );
        setState(() {
          _selectedFilePath = filePath;
          _selectedSourceFileName = fileNameHint;
          _titleController.text = nextTitle;
          _textController.clear();
          _extractedImages = const <ExtractedImageModel>[];
          _isExtracting = false;
          _setupStatus = '$hintMessage$ocrStatusSuffix';
        });
        _syncInputReadiness(notifyWizardUi: true);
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

      if (extracted.trim().isEmpty && extractedImages.isNotEmpty) {
        final imageCount = extractedImages.length;
        final message =
            'No readable text found, but extracted $imageCount embedded image${imageCount == 1 ? '' : 's'}.$ocrStatusSuffix';
        final nextTitle = _resolvedTitleForSelectedSource(
          suggestedStudyFileTitle(fileNameHint),
        );
        setState(() {
          _selectedFilePath = filePath;
          _selectedSourceFileName = fileNameHint;
          _titleController.text = nextTitle;
          _textController.clear();
          _extractedImages = extractedImages;
          _isExtracting = false;
          _setupStatus = message;
        });
        _syncInputReadiness(notifyWizardUi: true);
        _refreshGuidedStep();
        ModernToast.show(
          context,
          message: message,
          type: ToastType.info,
          duration: const Duration(milliseconds: 2400),
        );
        await OnboardingService.markUploaded();
        return;
      }

      final imageCount = extractedImages.length;
      final readyMessage = _usesOfflineExtraction
          ? 'File ready. Offline mode will use the exact text.'
          : 'File ready. Generate quiz questions to continue.';
      final statusWithImages = isOcrMergedDocumentUpload
          ? '$readyMessage Embedded-image OCR text merged into extracted content.$ocrStatusSuffix'
          : imageCount > 0
          ? '$readyMessage Embedded images linked: $imageCount.$ocrStatusSuffix'
          : '$readyMessage No embedded images found.$ocrStatusSuffix';
      final nextTitle = _resolvedTitleForSelectedSource(
        suggestedStudyFileTitle(fileNameHint),
      );

      setState(() {
        _selectedFilePath = filePath;
        _selectedSourceFileName = fileNameHint;
        _titleController.text = nextTitle;
        _textController.text = extracted;
        _extractedImages = extractedImages;
        _isExtracting = false;
        _setupStatus = statusWithImages;
      });
      _syncInputReadiness(notifyWizardUi: true);
      ModernToast.show(
        context,
        message: isOcrMergedDocumentUpload
            ? 'File extracted successfully. Embedded-image OCR text was merged when useful.'
            : imageCount > 0
            ? 'File extracted successfully with $imageCount embedded image${imageCount == 1 ? '' : 's'}.'
            : 'File extracted successfully. No embedded images found in this file.',
        type: ToastType.success,
        duration: const Duration(milliseconds: 2200),
      );
      _refreshGuidedStep();
      await OnboardingService.markUploaded();
      _schedulePostExtractionHelperDialog(extracted);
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
    if (_isGenerateFlowBusy) {
      return false;
    }

    if (mounted) {
      setState(() {
        _isGenerateActionLocked = true;
      });
    } else {
      _isGenerateActionLocked = true;
    }

    try {
      final requestBeforeAd = _resolveGenerationRequestSnapshot(
        showValidationFeedback: true,
      );
      if (requestBeforeAd == null) {
        return false;
      }

      final accessGranted = await _requestQuizActionAccess(
        QuizAdAction.generateQuiz,
      );
      if (!accessGranted) {
        return false;
      }

      unawaited(_refreshGenerationEnvironment());
      final requestAfterAd = _resolveGenerationRequestSnapshot(
        showValidationFeedback: true,
        postAdValidation: true,
      );
      if (requestAfterAd == null) {
        return false;
      }

      final title = requestAfterAd.title;
      final text = requestAfterAd.sourceText;
      final requestedQuizTypes = requestAfterAd.requestedQuizTypes;
      final requestedTypeCounts = requestAfterAd.requestedTypeCounts;
      final generatedSourceFile = requestAfterAd.generatedSourceFile;
      final generatedSourceType = requestAfterAd.generatedSourceType;

      final previousGeneratedSourceFile = _findStudyFileByName(
        generatedSourceFile,
      );
      final optimisticImagesSnapshot = List<ExtractedImageModel>.from(
        _extractedImages,
      );
      var insertedOptimisticPlaceholder = false;
      var generationCompleted = false;

      void rollbackOptimisticPlaceholderIfNeeded() {
        if (generationCompleted || !insertedOptimisticPlaceholder) {
          return;
        }
        _rollbackGeneratedQuizSetPlaceholder(
          sourceFileName: generatedSourceFile,
          previousFile: previousGeneratedSourceFile,
        );
        insertedOptimisticPlaceholder = false;
      }

      try {
        setState(() {
          _isGenerating = true;
          _activeGeneratingSourceFileName = generatedSourceFile;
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

        _insertGeneratedQuizSetPlaceholder(
          sourceFileName: generatedSourceFile,
          extractedText: text,
          extractedImages: optimisticImagesSnapshot,
        );
        insertedOptimisticPlaceholder = true;

        final result = await _service.createQuestionsAndSaveWithConfig(
          config: QuizGenerationConfig(
            title: title,
            rawNoteText: text,
            filePath: _selectedFilePath,
            sourceFileNameOverride: generatedSourceFile,
            sourceFileTypeOverride: generatedSourceType,
            difficulty: _difficulty,
            exactMode: _exactMode,
            aiOnlyMode: _aiOnlyMode,
            quizTypes: requestedQuizTypes,
            questionCountByType: requestedTypeCounts,
          ),
        );
        generationCompleted = true;

        if (!mounted) {
          return false;
        }

        ModernToast.show(
          context,
          message:
              'Quiz created successfully. Generated ${result.questionCount} questions.',
          type: ToastType.success,
        );
        final generatedImagesSnapshot = List<ExtractedImageModel>.from(
          _extractedImages,
        );
        setState(() {
          _setupStatus = result.execution.usesOfflineExtraction
              ? 'Offline quiz generated from your source text.'
              : 'Quiz generated. Start a quiz set to continue.';
          _selectedFilePath = null;
          _selectedSourceFileName = null;
          _extractedImages = const <ExtractedImageModel>[];
        });
        _insertGeneratedQuizSetPlaceholder(
          sourceFileName: generatedSourceFile,
          extractedText: result.extractedText,
          extractedImages: generatedImagesSnapshot,
        );
        if (mounted) {
          setState(() {
            _setupStatus = 'Saving quiz and updating Upload list...';
          });
        }
        _titleController.clear();
        _lastAutoSuggestedTitle = '';
        _textController.clear();
        await _runGenerationSuccessFollowUps(
          result: result,
          requestedQuizTypes: requestedQuizTypes,
          requestedTypeCounts: requestedTypeCounts,
          sourceFileName: generatedSourceFile,
          extractedImages: generatedImagesSnapshot,
          guidedStep: guidedStep,
        );
        await _completeActiveCreationCouponSessionIfNeeded(
          source: 'generation_success',
        );
        if (mounted) {
          setState(() {
            _setupStatus = 'Quiz ready. It is now visible in Upload.';
          });
        }
        return true;
      } on StateError catch (e) {
        rollbackOptimisticPlaceholderIfNeeded();
        if (!mounted) {
          return false;
        }
        final userMessage = QuizGenerationFeedbackService.messageForError(e);
        final statusMessage = QuizGenerationFeedbackService.statusForError(e);
        setState(() => _setupStatus = statusMessage);
        ModernToast.show(
          context,
          message: userMessage,
          type: ToastType.error,
          duration: const Duration(milliseconds: 3200),
        );
      } on PlatformException catch (e, stackTrace) {
        rollbackOptimisticPlaceholderIfNeeded();
        unawaited(
          _logUnexpectedGenerationFailure(
            stage: 'generate_platform_exception',
            error: e,
            stackTrace: stackTrace,
          ),
        );
        if (!mounted) {
          return false;
        }
        final userMessage =
            QuizGenerationFeedbackService.messageForUnexpectedError(e);
        setState(
          () => _setupStatus =
              QuizGenerationFeedbackService.statusForUnexpectedError(e),
        );
        ModernToast.show(
          context,
          message: userMessage,
          type: ToastType.error,
          duration: const Duration(milliseconds: 3200),
        );
      } catch (e, stackTrace) {
        rollbackOptimisticPlaceholderIfNeeded();
        unawaited(
          _logUnexpectedGenerationFailure(
            stage: 'generate_unexpected_exception',
            error: e,
            stackTrace: stackTrace,
          ),
        );
        if (!mounted) {
          return false;
        }
        final userMessage =
            QuizGenerationFeedbackService.messageForUnexpectedError(e);
        setState(
          () => _setupStatus =
              QuizGenerationFeedbackService.statusForUnexpectedError(e),
        );
        ModernToast.show(
          context,
          message: userMessage,
          type: ToastType.error,
          duration: const Duration(milliseconds: 3200),
        );
      } finally {
        if (mounted) {
          setState(() {
            _isGenerating = false;
            _activeGeneratingSourceFileName = null;
          });
        }
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _isGenerateActionLocked = false;
        });
      } else {
        _isGenerateActionLocked = false;
      }
    }
  }

  Future<void> _runGenerationSuccessFollowUps({
    required NoteToQuizResult result,
    required Set<QuizType> requestedQuizTypes,
    required Map<QuizType, int> requestedTypeCounts,
    required String? sourceFileName,
    required List<ExtractedImageModel> extractedImages,
    required bool guidedStep,
  }) async {
    final syncPayload = {
      'id': '${result.noteId}_${DateTime.now().millisecondsSinceEpoch}',
      'note_id': result.noteId,
      'question_count': result.questionCount,
      'difficulty': _difficulty,
      'quiz_types': requestedQuizTypes.map((e) => e.id).toList(),
      'quiz_type_question_counts': {
        for (final entry in requestedTypeCounts.entries)
          entry.key.id: entry.value,
      },
      'generation_mode': result.execution.mode.name,
      'generation_status_label': result.execution.statusLabel,
      'device_online': result.execution.deviceOnline,
      'ai_available': result.execution.aiAvailable,
      'source_file': sourceFileName,
      'relevance_score': result.reportCard.relevanceScore,
      'coverage_percent': result.reportCard.coveragePercent,
      'coverage_score': result.reportCard.coverageScore,
      'duplicate_removed_percent': result.reportCard.duplicateRemovedPercent,
      'rejected_count_off_topic': result.reportCard.rejectedCountOffTopic,
      'rejected_count_duplicate_same_type':
          result.reportCard.rejectedCountDuplicateSameType,
      'accepted_count': result.reportCard.acceptedCount,
      'preview_fingerprint': result.preview.fingerprint,
      'preview_estimated_question_count': result.preview.estimatedQuestionCount,
      'preview_average_confidence': result.preview.averageConfidence,
      'preview_enabled_item_count': result.preview.enabledItems.length,
      'preview_group_count': result.preview.groups.length,
      'extracted_image_count': extractedImages.length,
      'created_at': DateTime.now().toIso8601String(),
    };

    // Keep the UI responsive: refresh visible Upload data first.
    await QuizGenerationFollowUpService.runSteps(
      steps: {'reload_files': _loadFiles},
      onStepError: (step, error, stackTrace) => _logUnexpectedGenerationFailure(
        stage: 'post_generation_$step',
        error: error,
        stackTrace: stackTrace,
      ),
    );

    if (guidedStep && mounted) {
      setState(() {
        _guidedCompleted = true;
      });
    }

    try {
      await AchievementService.instance.recordQuizSetCreated(
        selectedQuizTypeCount: requestedQuizTypes.length,
      );
      if (mounted) {
        unawaited(
          AchievementUnlockFeedbackService.checkAndNotify(
            context,
            trigger: 'quiz_set_created',
          ),
        );
      }
    } catch (error, stackTrace) {
      await _logUnexpectedGenerationFailure(
        stage: 'post_generation_record_achievement',
        error: error,
        stackTrace: stackTrace,
      );
    }

    // Run non-critical follow-up work in the background.
    final deferredSteps = <String, Future<void> Function()>{
      if (sourceFileName != null && sourceFileName.trim().isNotEmpty)
        'persist_extracted_images': () => _persistExtractedImagesForSourceFile(
          sourceFileName: sourceFileName,
          extractedText: result.extractedText,
          extractedImages: extractedImages,
        ),
      if (sourceFileName != null && sourceFileName.trim().isNotEmpty)
        'reload_files_after_image_persist': _loadFiles,
      'mark_generated': OnboardingService.markGenerated,
      if (sourceFileName != null && sourceFileName.trim().isNotEmpty)
        'save_source_file_quiz_set_config': () =>
            _saveGeneratedSourceFileQuizSetConfig(
              sourceFileName: sourceFileName,
              difficulty: _difficulty,
              requestedQuizTypes: requestedQuizTypes,
              requestedTypeCounts: requestedTypeCounts,
            ),
      'sync_queue': () => _sync.enqueueChange(
        entityType: 'quiz_generation',
        action: 'create',
        payload: syncPayload,
      ),
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false))
        'show_generation_report': () => _showGenerationReportCard(result),
    };

    unawaited(
      QuizGenerationFollowUpService.runSteps(
        steps: deferredSteps,
        onStepError: (step, error, stackTrace) =>
            _logUnexpectedGenerationFailure(
              stage: 'post_generation_$step',
              error: error,
              stackTrace: stackTrace,
            ),
      ),
    );
  }

  StudyFileModel? _findStudyFileByName(String? sourceFileName) {
    final normalized = sourceFileName?.trim().toLowerCase() ?? '';
    if (normalized.isEmpty) {
      return null;
    }
    for (final file in _files) {
      if (file.fileName.trim().toLowerCase() == normalized) {
        return file;
      }
    }
    return null;
  }

  void _rollbackGeneratedQuizSetPlaceholder({
    required String? sourceFileName,
    required StudyFileModel? previousFile,
  }) {
    if (!mounted) {
      return;
    }
    final normalized = sourceFileName?.trim().toLowerCase() ?? '';
    if (normalized.isEmpty) {
      return;
    }

    setState(() {
      final next = List<StudyFileModel>.from(_files, growable: true)
        ..removeWhere(
          (file) => file.fileName.trim().toLowerCase() == normalized,
        );
      if (previousFile != null) {
        next.insert(0, previousFile);
      }
      _files = next;
    });
  }

  void _insertGeneratedQuizSetPlaceholder({
    required String? sourceFileName,
    required String extractedText,
    required List<ExtractedImageModel> extractedImages,
  }) {
    if (!mounted) {
      return;
    }
    final normalizedFileName = sourceFileName?.trim() ?? '';
    if (normalizedFileName.isEmpty) {
      return;
    }

    final normalizedNameLower = normalizedFileName.toLowerCase();
    final existingIndex = _files.indexWhere(
      (file) => file.fileName.trim().toLowerCase() == normalizedNameLower,
    );

    final inferredType = _normalizeUploadExtension(
      _extractExtension(normalizedFileName),
    );
    final resolvedType = inferredType.isEmpty
        ? (existingIndex >= 0 ? _files[existingIndex].fileType : 'manual')
        : inferredType;
    final existing = existingIndex >= 0 ? _files[existingIndex] : null;
    final updated = StudyFileModel(
      id: existing?.id,
      fileName: normalizedFileName,
      fileType: resolvedType,
      extractedText: extractedText,
      extractedImages: extractedImages,
      createdAt: existing?.createdAt ?? DateTime.now(),
    );

    setState(() {
      final next = List<StudyFileModel>.from(_files, growable: true);
      if (existingIndex >= 0) {
        next.removeAt(existingIndex);
      }
      next.insert(0, updated);
      _files = next;
    });
  }

  Future<void> _persistExtractedImagesForSourceFile({
    required String sourceFileName,
    required String extractedText,
    required List<ExtractedImageModel> extractedImages,
  }) async {
    final normalizedFileName = sourceFileName.trim();
    if (normalizedFileName.isEmpty) {
      return;
    }

    final normalizedImages = extractedImages
        .where((image) => image.path.trim().isNotEmpty)
        .map((image) => image.copyWith(sourceFileName: normalizedFileName))
        .toList(growable: false);

    StudyFileModel? existingFile;
    for (final file in _files) {
      if (file.fileName.trim().toLowerCase() ==
          normalizedFileName.toLowerCase()) {
        existingFile = file;
        break;
      }
    }

    final inferredType = _normalizeUploadExtension(
      _extractExtension(normalizedFileName),
    );
    final resolvedFileType = (existingFile?.fileType.trim().isNotEmpty ?? false)
        ? existingFile!.fileType
        : (inferredType.isNotEmpty ? inferredType : 'manual');

    await _db.insertStudyFile(
      StudyFileModel(
        fileName: normalizedFileName,
        fileType: resolvedFileType,
        extractedText: extractedText,
        extractedImages: normalizedImages,
        createdAt: existingFile?.createdAt ?? DateTime.now(),
      ),
    );
  }

  Future<void> _logUnexpectedGenerationFailure({
    required String stage,
    required Object error,
    required StackTrace stackTrace,
  }) async {
    await OperationalEventService.logEvent(
      'quiz_generation_unexpected_failure',
      fields: {
        'stage': stage,
        'error_type': error.runtimeType.toString(),
        'message': QuizGenerationFeedbackService.debugSummaryForError(error),
        'stack_head': stackTrace.toString().split('\n').first,
      },
    );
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

  void _closeCreateQuizFlow() {
    unawaited(
      _refundActiveCreationCouponSessionIfNeeded(
        source: 'inline_create_flow_cancel',
      ),
    );
    setState(() {
      _creatingQuizFlow = false;
      _createQuizStep = _createStepTitle;
      _setupStatus = _usesOfflineExtraction
          ? 'Ready to extract content and build quiz questions offline.'
          : 'Ready to upload and generate quiz questions.';
    });
  }

  bool _shouldConfirmDiscardCreateQuizFlow() {
    return _createQuizStep != _createStepTitle ||
        _selectedQuizTypes.isNotEmpty ||
        _quizTypeQuestionCounts.isNotEmpty ||
        _focusedQuizTypeExample != null ||
        _titleController.text.trim().isNotEmpty ||
        _textController.text.trim().isNotEmpty ||
        _isExtracting ||
        _isGenerateFlowBusy;
  }

  Future<bool> _showCreateQuizDiscardDialog(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Discard quiz creation?'),
          content: const Text(
            'If you leave now, your current quiz creation progress will be discarded.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Continue'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Discard'),
            ),
          ],
        );
      },
    );
    return result ?? false;
  }

  Future<void> _popCreateQuizWizard(BuildContext wizardContext) async {
    if (!mounted) {
      return;
    }
    setState(() => _allowImmediateCreateQuizWizardPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (wizardContext.mounted) {
      Navigator.of(wizardContext).pop();
    }
  }

  Future<void> _handleCreateQuizWizardBackPressed(
    BuildContext wizardContext,
    {
      bool bypassDiscardConfirmation = false,
    }
  ) async {
    if (_allowImmediateCreateQuizWizardPop ||
        !wizardContext.mounted ||
        _createQuizExitInProgress) {
      return;
    }
    _createQuizExitInProgress = true;
    if (bypassDiscardConfirmation) {
      await _refundActiveCreationCouponSessionIfNeeded(
        source: 'wizard_back_bypass',
      );
      await _popCreateQuizWizard(wizardContext);
      _createQuizExitInProgress = false;
      return;
    }
    if (!_shouldConfirmDiscardCreateQuizFlow()) {
      await _refundActiveCreationCouponSessionIfNeeded(
        source: 'wizard_back_without_confirmation',
      );
      await _popCreateQuizWizard(wizardContext);
      _createQuizExitInProgress = false;
      return;
    }
    if (_createQuizExitDialogOpen) {
      _createQuizExitInProgress = false;
      return;
    }

    _createQuizExitDialogOpen = true;
    final shouldDiscard = await _showCreateQuizDiscardDialog(wizardContext);
    _createQuizExitDialogOpen = false;

    if (shouldDiscard && wizardContext.mounted) {
      await _refundActiveCreationCouponSessionIfNeeded(
        source: 'wizard_back_discard_confirmation',
      );
      await _popCreateQuizWizard(wizardContext);
    }
    _createQuizExitInProgress = false;
  }

  bool _isCurrentCreateStepReady() {
    final hasTitle =
        _titleInputReady || _hasValidTitleInput(_titleController.text);
    final hasSource =
        _sourceInputReady || _hasUsableSourceText(_textController.text);
    switch (_createQuizStep) {
      case _createStepTitle:
        return hasTitle;
      case _createStepDifficulty:
        return true;
      case _createStepQuizType:
        return _selectedQuizTypes.isNotEmpty;
      case _createStepContent:
        return hasTitle && hasSource;
      default:
        return false;
    }
  }

  Future<bool> _nextCreateQuizStep() async {
    _syncInputReadiness(notifyWizardUi: true);

    if (!_isCurrentCreateStepReady()) {
      return false;
    }

    if (_createQuizStep < _createStepContent) {
      var movedToContentStep = false;
      setState(() {
        _createQuizStep += 1;
        if (_createQuizStep == _createStepDifficulty) {
          _setupStatus = 'Step 2: Choose difficulty.';
        } else if (_createQuizStep == _createStepQuizType) {
          _setupStatus = 'Step 3: Select one or more quiz types.';
        } else if (_createQuizStep == _createStepContent) {
          movedToContentStep = true;
          _setupStatus = _usesOfflineExtraction
              ? 'Step 4: Extract content, review source text, then generate the offline quiz.'
              : 'Step 4: Upload source text and generate.';
        }
      });
      _syncInputReadiness(notifyWizardUi: true);
      if (movedToContentStep) {
        _resetCreateWizardScrollPosition();
      }
      return false;
    }

    final hasInternet = await _ensureInternetForCreateQuiz();
    if (!hasInternet) {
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
    final hasInternet = await _ensureInternetForCreateQuiz();
    if (!hasInternet || !mounted) {
      return;
    }

    await _ensureActiveCreationCouponSessionId();

    final accessGranted = await _requestQuizActionAccess(
      QuizAdAction.createQuiz,
    );
    if (!accessGranted || !mounted) {
      if (_consumedCouponPurposesForActiveSession.isEmpty) {
        await _clearActiveCreationCouponSessionState();
      }
      return;
    }
    await _openCreateQuizWizardPage();
  }

  Future<void> _openCreateQuizWizardPage() async {
    if (!mounted) {
      return;
    }

    _ensureTitleFromSelectedFile();
    _syncInputReadiness(notifyWizardUi: true);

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
      _allowImmediateCreateQuizWizardPop = false;
    });

    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (wizardContext) {
            return StatefulBuilder(
              builder: (wizardContext, setWizardState) {
                _refreshCreateQuizWizardUi = () {
                  if (wizardContext.mounted) {
                    setWizardState(() {});
                  }
                };
                final theme = Theme.of(wizardContext);
                final media = MediaQuery.of(wizardContext);
                final keyboardInset = media.viewInsets.bottom;
                final keyboardVisible = keyboardInset > 0;
                final isFinalStep = _createQuizStep == _createStepContent;
                final editingSourceText =
                    isFinalStep && _extractedTextFocusNode.hasFocus;
                final collapseActionRow = keyboardVisible && editingSourceText;
                final editorHeight = collapseActionRow
                    ? 150.0
                    : (keyboardVisible
                          ? 170.0
                          : (media.size.height < 760 ? 170.0 : 220.0));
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

                Future<void> goBack() async {
                  if (_createQuizStep == _createStepTitle) {
                    await _handleCreateQuizWizardBackPressed(
                      wizardContext,
                      bypassDiscardConfirmation: true,
                    );
                    return;
                  }
                  _previousCreateQuizStep();
                  setWizardState(() {});
                }

                return PopScope<void>(
                  canPop: _allowImmediateCreateQuizWizardPop,
                  onPopInvokedWithResult: (didPop, result) async {
                    if (didPop) {
                      return;
                    }
                    if (_allowImmediateCreateQuizWizardPop && mounted) {
                      setState(
                        () => _allowImmediateCreateQuizWizardPop = false,
                      );
                      return;
                    }
                    await _handleCreateQuizWizardBackPressed(
                      wizardContext,
                      bypassDiscardConfirmation: true,
                    );
                  },
                  child: Scaffold(
                    appBar: AppBar(
                      leading: BackButton(
                        onPressed: () {
                          unawaited(
                            _handleCreateQuizWizardBackPressed(
                              wizardContext,
                              bypassDiscardConfirmation: true,
                            ),
                          );
                        },
                      ),
                      title: const Text('Create a Quiz'),
                    ),
                    body: SafeArea(
                      child: AnimatedPadding(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        padding: EdgeInsets.only(
                          bottom: keyboardVisible ? 4 : 0,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!(keyboardVisible && isFinalStep)) ...[
                                _buildJourneyCard(
                                  theme,
                                  title: stepLabel,
                                  subtitle: _setupStatus,
                                  progress: _normalizedCreateFlowProgress(),
                                  icon: isFinalStep
                                      ? Icons.auto_awesome_rounded
                                      : Icons.extension_rounded,
                                  accentColor: theme.colorScheme.primary,
                                ),
                                const SizedBox(height: 10),
                              ],
                              Expanded(
                                child: AppSectionCard(
                                  accentColor: theme.colorScheme.primary,
                                  child: SingleChildScrollView(
                                    controller:
                                        _createQuizWizardScrollController,
                                    keyboardDismissBehavior:
                                        ScrollViewKeyboardDismissBehavior
                                            .onDrag,
                                    padding: EdgeInsets.only(
                                      bottom: keyboardInset + 16,
                                    ),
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
                              ),
                              if (!collapseActionRow) ...[
                                SizedBox(height: keyboardVisible ? 6 : 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed:
                                            (_isExtracting ||
                                                _isGenerateFlowBusy)
                                            ? null
                                            : goBack,
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size(
                                            0,
                                            _buttonHeight,
                                          ),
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
                                                _isGenerateFlowBusy ||
                                                !_isCurrentCreateStepReady())
                                            ? null
                                            : goNext,
                                        icon: Icon(
                                          isFinalStep
                                              ? Icons.auto_awesome_rounded
                                              : Icons.arrow_forward_rounded,
                                        ),
                                        label: Text(
                                          isFinalStep
                                              ? _generateButtonLabel()
                                              : 'Next',
                                        ),
                                        style: FilledButton.styleFrom(
                                          minimumSize: const Size(
                                            0,
                                            _buttonHeight,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      );
    } finally {
      _refreshCreateQuizWizardUi = null;
      _createQuizExitDialogOpen = false;
      _allowImmediateCreateQuizWizardPop = false;
    }

    if (generatedQuiz && mounted) {
      await _showPostCreationNextStepDialog(guidedMode: widget.guidedMode);
      if (!mounted) {
        return;
      }
      if (widget.guidedMode) {
        await widget.onGuidedGenerateComplete?.call();
        widget.onQuizCreated?.call();
      }
    }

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

  double _normalizedCreateFlowProgress() {
    return ((_createQuizStep + 1) / 4).clamp(0.0, 1.0);
  }

  double _normalizedGuidedFlowProgress() {
    return ((_guidedStep + 1) / 5).clamp(0.0, 1.0);
  }

  Widget _buildJourneyCard(
    ThemeData theme, {
    required String title,
    required String subtitle,
    required double progress,
    required IconData icon,
    Color? accentColor,
  }) {
    final accent = accentColor ?? theme.colorScheme.primary;
    final clampedProgress = progress.clamp(0.0, 1.0).toDouble();
    return AppSectionCard(
      accentColor: accent,
      backgroundColor: Color.alphaBlend(
        accent.withValues(alpha: 0.08),
        theme.colorScheme.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionHeader(
            title: title,
            description: subtitle,
            icon: icon,
            accentColor: accent,
            trailing: AppMetricPill(
              label: 'Progress',
              value: '${(clampedProgress * 100).round()}%',
              accentColor: accent,
            ),
          ),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: clampedProgress == 0 ? 0.06 : clampedProgress,
              minHeight: 10,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveStatusCard(ThemeData theme) {
    final busy = _isExtracting || _isGenerating;
    final title = busy
        ? (_isGenerating ? 'Generating quiz' : 'Extracting content')
        : 'Ready for your next step';
    return AppInfoBanner(
      icon: busy ? Icons.auto_mode_rounded : Icons.check_circle_outline_rounded,
      title: title,
      message: _setupStatus,
      accentColor: busy ? theme.colorScheme.primary : AppTheme.successColor,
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
        LayoutBuilder(
          builder: (context, constraints) {
            const spacing = 10.0;
            const safeEdgeInset = 2.0;

            final maxWidth = constraints.maxWidth;
            final columns = maxWidth >= 900 ? 3 : (maxWidth >= 480 ? 2 : 1);
            final safeContentWidth = (maxWidth - (safeEdgeInset * 2)).clamp(
              140.0,
              maxWidth,
            );
            final totalSpacing = spacing * (columns - 1);
            final tileWidth = (safeContentWidth - totalSpacing) / columns;

            return Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: safeEdgeInset,
                vertical: 2,
              ),
              child: Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: studyQuizTypes()
                    .map((type) {
                      final selected = _selectedQuizTypes.contains(type);
                      return SizedBox(
                        width: tileWidth,
                        child: _QuizTypeOptionTile(
                          key: ValueKey<String>('create-quiz-type-${type.id}'),
                          label: type.label,
                          icon: _quizTypeIcon(type),
                          selected: selected,
                          guided: guidedExperience,
                          onTap: () => _toggleQuizTypeSelection(
                            type,
                            !selected,
                            onUiChanged: onUiChanged,
                          ),
                        ),
                      );
                    })
                    .toList(growable: false),
              ),
            );
          },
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
                  subtitle: 'Select a type to preview it.',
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
      ],
    );
  }

  Widget _buildContentComposer(
    ThemeData theme,
    double editorHeight, {
    required bool guidedExperience,
    VoidCallback? onUiChanged,
  }) {
    final pendingGeneratedFileName = _isGenerating
        ? ((_activeGeneratingSourceFileName?.trim().isNotEmpty ?? false)
              ? _activeGeneratingSourceFileName!.trim()
              : (_resolveGeneratedSourceFileName(
                      title: _titleController.text.trim(),
                    )?.trim() ??
                    ''))
        : '';

    return Stack(
      children: [
        Column(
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
                  selected: _sourceInputReady,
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
            if (pendingGeneratedFileName.isNotEmpty) ...[
              const SizedBox(height: 10),
              AppInfoBanner(
                icon: Icons.save_alt_rounded,
                title: 'Saving to Upload',
                message: pendingGeneratedFileName,
                accentColor: theme.colorScheme.primary,
              ),
            ],
            if (_extractedImages.isNotEmpty) ...[
              const SizedBox(height: 10),
              _buildExtractedImagesCard(theme),
            ],
            const SizedBox(height: 10),
            Text(
              _usesOfflineExtraction
                  ? 'Upload a file or paste notes, then review the parsed result.'
                  : 'Upload a file or paste notes, then generate your quiz.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            SizedBox(
              key: _extractedTextFieldKey,
              height: editorHeight,
              child: TextField(
                controller: _textController,
                focusNode: _extractedTextFocusNode,
                onChanged: (_) =>
                    _handleInteractiveInputChanged(onUiChanged: onUiChanged),
                scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 260),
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
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _isExtracting || _isGenerateFlowBusy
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
        ),
        if (_isGenerating) _buildGenerationProgressOverlay(theme),
      ],
    );
  }

  Widget _buildGenerationProgressOverlay(ThemeData theme) {
    return Positioned.fill(
      child: AbsorbPointer(
        child: Container(
          key: const ValueKey<String>('create-quiz-generating-overlay'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              theme.colorScheme.surface.withValues(alpha: 0.8),
              theme.colorScheme.surfaceContainerLowest,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          alignment: Alignment.center,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: theme.colorScheme.outlineVariant),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 22,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      height: 34,
                      width: 34,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Generating quiz...',
                      key: const ValueKey<String>(
                        'create-quiz-generating-label',
                      ),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Please wait while we prepare your questions.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _createStepTitleLabel(int step) {
    switch (step) {
      case _createStepTitle:
        return 'Name your quiz set';
      case _createStepDifficulty:
        return 'Choose the generation style';
      case _createStepQuizType:
        return 'Pick the quiz formats';
      case _createStepContent:
      default:
        return _usesOfflineExtraction
            ? 'Review the source text and build'
            : 'Add content and generate';
    }
  }

  String _createStepDescriptionLabel(int step) {
    switch (step) {
      case _createStepTitle:
        return 'Add a clear title.';
      case _createStepDifficulty:
        return 'Choose how exact the generator should be.';
      case _createStepQuizType:
        return 'Choose the quiz formats to build.';
      case _createStepContent:
      default:
        return 'Add source text, then generate your quiz.';
    }
  }

  IconData _createStepIcon(int step) {
    switch (step) {
      case _createStepTitle:
        return Icons.title_rounded;
      case _createStepDifficulty:
        return Icons.tune_rounded;
      case _createStepQuizType:
        return Icons.widgets_rounded;
      case _createStepContent:
      default:
        return _usesOfflineExtraction
            ? Icons.rule_folder_rounded
            : Icons.auto_awesome_rounded;
    }
  }

  Widget _buildCreateStepShell({
    required ThemeData theme,
    required int step,
    required Widget child,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSectionHeader(
          eyebrow: 'Smart Quiz Generator',
          title: _createStepTitleLabel(step),
          description: _createStepDescriptionLabel(step),
          icon: _createStepIcon(step),
          accentColor: theme.colorScheme.primary,
          trailing: AppMetricPill(
            label: 'Step',
            value: '${step + 1}/4',
            icon: Icons.auto_mode_rounded,
            accentColor: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(height: 10),
        const SizedBox(height: 14),
        child,
      ],
    );
  }

  Widget _buildCreateQuizStepContent(
    ThemeData theme,
    double editorHeight, {
    VoidCallback? onUiChanged,
  }) {
    if (_createQuizStep == _createStepTitle) {
      final titleText = _titleController.text.trim();
      final selectedFileName = _selectedSourceDisplayName()?.trim() ?? '';
      final suggestedFileTitle = selectedFileName.isEmpty
          ? ''
          : suggestedStudyFileTitle(selectedFileName);
      final displayTitle = titleText.isNotEmpty
          ? titleText
          : suggestedFileTitle;
      final showTitlePreview = displayTitle.isNotEmpty;
      return _buildCreateStepShell(
        theme: theme,
        step: _createStepTitle,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _titleController,
              onChanged: (_) =>
                  _handleInteractiveInputChanged(onUiChanged: onUiChanged),
              decoration: const InputDecoration(
                labelText: 'Study file title',
                hintText: 'Example: Communication Basics Reviewer',
                border: OutlineInputBorder(),
              ),
            ),
            if (showTitlePreview) ...[
              const SizedBox(height: 10),
              AppInfoBanner(
                icon: Icons.title_rounded,
                title: 'Quiz set name preview',
                message: displayTitle,
                accentColor: theme.colorScheme.primary,
              ),
            ],
          ],
        ),
      );
    }

    if (_createQuizStep == _createStepDifficulty) {
      return _buildCreateStepShell(
        theme: theme,
        step: _createStepDifficulty,
        child: Column(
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
                  locked: _areAiDifficultyModesLocked,
                  onTap: () => _handleDifficultyChipTap(
                    'easy',
                    false,
                    onUpdated: onUiChanged,
                  ),
                ),
                _DifficultyChip(
                  label: 'Medium',
                  selected: _difficulty == 'medium' && !_exactMode,
                  locked: _areAiDifficultyModesLocked,
                  onTap: () => _handleDifficultyChipTap(
                    'medium',
                    false,
                    onUpdated: onUiChanged,
                  ),
                ),
                _DifficultyChip(
                  label: 'Hard',
                  selected: _difficulty == 'hard' && !_exactMode,
                  locked: _areAiDifficultyModesLocked,
                  onTap: () => _handleDifficultyChipTap(
                    'hard',
                    false,
                    onUpdated: onUiChanged,
                  ),
                ),
                _DifficultyChip(
                  label: 'Exact',
                  selected: _exactMode,
                  onTap: () => _handleDifficultyChipTap(
                    'exact',
                    true,
                    onUpdated: onUiChanged,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(_difficultyGuidanceText(), style: theme.textTheme.bodySmall),
            if (_showAiIntegrationNotice) ...[
              const SizedBox(height: 12),
              _buildAiIntegrationCard(theme),
            ],
          ],
        ),
      );
    }

    if (_createQuizStep == _createStepQuizType) {
      return _buildCreateStepShell(
        theme: theme,
        step: _createStepQuizType,
        child: _buildQuizTypeSelectionContent(
          theme,
          guidedExperience: widget.guidedMode,
          onUiChanged: onUiChanged,
        ),
      );
    }

    return _buildCreateStepShell(
      theme: theme,
      step: _createStepContent,
      child: _buildContentComposer(
        theme,
        editorHeight,
        guidedExperience: widget.guidedMode,
        onUiChanged: onUiChanged,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (widget.guidedMode) {
      return SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final listHeight = constraints.maxHeight < 760 ? 200.0 : 260.0;
            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: AppPageFrame(
                padding: EdgeInsets.fromLTRB(
                  AppLayoutTokens.pageHorizontalPaddingForWidth(
                    constraints.maxWidth,
                  ),
                  AppLayoutTokens.pageVerticalPaddingForWidth(
                    constraints.maxWidth,
                  ),
                  AppLayoutTokens.pageHorizontalPaddingForWidth(
                    constraints.maxWidth,
                  ),
                  AppLayoutTokens.pageVerticalPaddingForWidth(
                        constraints.maxWidth,
                      ) +
                      4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildJourneyCard(
                      theme,
                      title: 'Quick setup',
                      subtitle:
                          'Tap Watch Ad to Create Quiz to start: Title -> Difficulty -> Quiz Type -> Content.',
                      progress: 0.22,
                      icon: Icons.rocket_launch_rounded,
                      accentColor: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 10),
                    _buildLiveStatusCard(theme),
                    const SizedBox(height: 10),
                    _buildCouponBalanceHint(
                      theme,
                      actionContextLabel: 'Create Quiz and Generate Quiz',
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: (_isExtracting || _isGenerateFlowBusy)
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
              ),
            );
          },
        ),
      );
    }

    if (!widget.guidedMode) {
      return SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compactHeight = constraints.maxHeight < 760;
            final editorHeight = compactHeight ? 180.0 : 240.0;
            final listHeight = compactHeight ? 200.0 : 260.0;
            final framePadding = EdgeInsets.fromLTRB(
              AppLayoutTokens.pageHorizontalPaddingForWidth(
                constraints.maxWidth,
              ),
              AppLayoutTokens.pageVerticalPaddingForWidth(constraints.maxWidth),
              AppLayoutTokens.pageHorizontalPaddingForWidth(
                constraints.maxWidth,
              ),
              AppLayoutTokens.pageVerticalPaddingForWidth(
                    constraints.maxWidth,
                  ) +
                  4,
            );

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
              final useScrollableCreateFlow = constraints.maxHeight < 440;
              final actionButtons = AppAdaptiveButtonGroup(
                breakpoint: 420,
                children: [
                  OutlinedButton(
                    onPressed: (_isExtracting || _isGenerateFlowBusy)
                        ? null
                        : _previousCreateQuizStep,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, _buttonHeight),
                    ),
                    child: Text(
                      _createQuizStep == _createStepTitle ? 'Back' : 'Previous',
                    ),
                  ),
                  FilledButton.icon(
                    onPressed:
                        (_isExtracting ||
                            _isGenerateFlowBusy ||
                            !_isCurrentCreateStepReady())
                        ? null
                        : _nextCreateQuizStep,
                    icon: Icon(
                      isFinalStep
                          ? Icons.auto_awesome_rounded
                          : Icons.arrow_forward_rounded,
                    ),
                    label: Text(isFinalStep ? _generateButtonLabel() : 'Next'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, _buttonHeight),
                    ),
                  ),
                ],
              );

              if (useScrollableCreateFlow) {
                return AppPageFrame(
                  padding: framePadding,
                  child: SingleChildScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              onPressed: (_isExtracting || _isGenerateFlowBusy)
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
                              onPressed: (_isExtracting || _isGenerateFlowBusy)
                                  ? null
                                  : _closeCreateQuizFlow,
                              child: const Text('Cancel'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        _buildJourneyCard(
                          theme,
                          title: stepLabel,
                          subtitle: _setupStatus,
                          progress: _normalizedCreateFlowProgress(),
                          icon: isFinalStep
                              ? Icons.auto_awesome_rounded
                              : Icons.extension_rounded,
                          accentColor: theme.colorScheme.primary,
                        ),
                        const SizedBox(height: 8),
                        _buildCouponBalanceHint(
                          theme,
                          actionContextLabel:
                              'Create Quiz and Generate Quiz',
                        ),
                        const SizedBox(height: 8),
                        AppSectionCard(
                          accentColor: theme.colorScheme.primary,
                          child: _buildCreateQuizStepContent(
                            theme,
                            editorHeight,
                          ),
                        ),
                        const SizedBox(height: 8),
                        actionButtons,
                      ],
                    ),
                  ),
                );
              }

              return AppPageFrame(
                padding: framePadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          onPressed: (_isExtracting || _isGenerateFlowBusy)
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
                          onPressed: (_isExtracting || _isGenerateFlowBusy)
                              ? null
                              : _closeCreateQuizFlow,
                          child: const Text('Cancel'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _buildJourneyCard(
                      theme,
                      title: stepLabel,
                      subtitle: _setupStatus,
                      progress: _normalizedCreateFlowProgress(),
                      icon: isFinalStep
                          ? Icons.auto_awesome_rounded
                          : Icons.extension_rounded,
                      accentColor: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 10),
                    _buildCouponBalanceHint(
                      theme,
                      actionContextLabel: 'Create Quiz and Generate Quiz',
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: AppSectionCard(
                        accentColor: theme.colorScheme.primary,
                        child: SingleChildScrollView(
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          child: _buildCreateQuizStepContent(
                            theme,
                            editorHeight,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    actionButtons,
                  ],
                ),
              );
            }

            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: AppPageFrame(
                padding: framePadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildLiveStatusCard(theme),
                    const SizedBox(height: 10),
                    _buildCouponBalanceHint(
                      theme,
                      actionContextLabel: 'Create Quiz and Generate Quiz',
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: (_isExtracting || _isGenerateFlowBusy)
                            ? null
                            : _handleCreateQuizPressed,
                        icon: const Icon(Icons.add_circle_outline_rounded),
                        label: const Text('Watch Ad to Create Quiz'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, _buttonHeight),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    _buildSourceFileQuizSetsList(theme, listHeight),
                  ],
                ),
              ),
            );
          },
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
        padding: const EdgeInsets.all(AppLayoutTokens.pagePadding),
        child: Column(
          children: [
            if (widget.guidedMode) ...[
              _buildJourneyCard(
                theme,
                title: '2-minute setup: Step ${_guidedStep + 1}/5',
                subtitle: _setupStatus,
                progress: _normalizedGuidedFlowProgress(),
                icon: Icons.auto_awesome_rounded,
                accentColor: theme.colorScheme.tertiary,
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
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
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
                                        color: AppTheme.successColor,
                                        width: 2,
                                      ),
                                    )
                                  : null,
                              focusedBorder: highlightedTitle
                                  ? const OutlineInputBorder(
                                      borderSide: BorderSide(
                                        color: AppTheme.successColor,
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
                                    locked: _areAiDifficultyModesLocked,
                                    onTap: () =>
                                        _handleDifficultyChipTap('easy', false),
                                  ),
                                  _DifficultyChip(
                                    label: 'Medium',
                                    selected:
                                        _difficulty == 'medium' && !_exactMode,
                                    locked: _areAiDifficultyModesLocked,
                                    onTap: () => _handleDifficultyChipTap(
                                      'medium',
                                      false,
                                    ),
                                  ),
                                  _DifficultyChip(
                                    label: 'Hard',
                                    selected:
                                        _difficulty == 'hard' && !_exactMode,
                                    locked: _areAiDifficultyModesLocked,
                                    onTap: () =>
                                        _handleDifficultyChipTap('hard', false),
                                  ),
                                  _DifficultyChip(
                                    label: 'Exact',
                                    selected: _exactMode,
                                    onTap: () =>
                                        _handleDifficultyChipTap('exact', true),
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
                        _buildLiveStatusCard(theme),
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
                                            _isGenerateFlowBusy ||
                                            !_hasSelectedQuizItemCount ||
                                            !_hasValidTitleInput(
                                              _titleController.text,
                                            ) ||
                                            !_hasUsableSourceText(
                                              _textController.text,
                                            )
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
                                    keyboardDismissBehavior:
                                        ScrollViewKeyboardDismissBehavior
                                            .onDrag,
                                    itemCount: _files.length,
                                    itemBuilder: (context, index) {
                                      final file = _files[index];
                                      return _buildSourceFileQuizSetTile(file);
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

  String? _resolveGeneratedSourceFileName({required String title}) {
    return resolveGeneratedStudyFileName(
      title: title,
      existingFileNames: _files.map((file) => file.fileName),
    );
  }

  String _resolveGeneratedSourceFileType({required String? sourceFileName}) {
    final extension = _normalizeUploadExtension(
      _extractExtension(sourceFileName ?? ''),
    );
    if (extension == 'pdf') {
      return 'pdf';
    }
    if (extension == 'doc' || extension == 'docx' || extension == 'docm') {
      return 'docx';
    }
    if (extension == 'ppt' || extension == 'pptx' || extension == 'pptm') {
      return 'pptx';
    }
    if (extension == 'txt' ||
        extension == 'text' ||
        extension == 'md' ||
        extension == 'csv' ||
        extension == 'json' ||
        extension == 'yaml' ||
        extension == 'yml' ||
        extension == 'xml' ||
        extension == 'html' ||
        extension == 'htm' ||
        extension == 'log' ||
        extension == 'rtf' ||
        extension == 'tsv' ||
        extension == 'ini' ||
        extension == 'cfg') {
      return 'text';
    }
    return _selectedFilePath == null ? 'manual' : 'file';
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

  bool _isOcrMergedDocumentUploadExtension(String extension) {
    final normalized = _normalizeUploadExtension(extension);
    return _ocrMergedDocumentExtensions.contains(normalized);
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
    final normalizedRawName = _extractFileName(rawName) ?? rawName;
    final cleaned = normalizedRawName.trim().isEmpty
        ? 'uploaded_file'
        : normalizedRawName.trim();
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

class _GenerationRequestSnapshot {
  const _GenerationRequestSnapshot({
    required this.title,
    required this.sourceText,
    required this.requestedQuizTypes,
    required this.requestedTypeCounts,
    required this.generatedSourceFile,
    required this.generatedSourceType,
  });

  final String title;
  final String sourceText;
  final Set<QuizType> requestedQuizTypes;
  final Map<QuizType, int> requestedTypeCounts;
  final String? generatedSourceFile;
  final String generatedSourceType;
}

class PostExtractionHelperDialog extends StatelessWidget {
  const PostExtractionHelperDialog({
    super.key,
    required this.onCopyPromptOnly,
    required this.onCopyAll,
    required this.onContinue,
  });

  final VoidCallback onCopyPromptOnly;
  final VoidCallback onCopyAll;
  final VoidCallback onContinue;

  Future<void> _openHelpVideo(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => const _ImproveTextHelpVideoDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxHeight = MediaQuery.of(context).size.height * 0.76;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 560),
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
              mainAxisSize: MainAxisSize.max,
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
                        Icons.content_paste_search_rounded,
                        color: theme.colorScheme.primary,
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        'Improve extracted text',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    _AnimatedHelpVideoButton(
                      onTap: () => _openHelpVideo(context),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'To make your quiz more accurate and reliable, you can copy the extracted text together with the suggested prompt below.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerLowest,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: theme.colorScheme.outlineVariant,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.auto_fix_high_rounded,
                                    size: 18,
                                    color: theme.colorScheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Suggested prompt',
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                postExtractionHelperPrompt,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.secondaryContainer
                                .withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.assignment_turned_in_rounded,
                                size: 18,
                                color: theme.colorScheme.secondary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Copy All automatically adds the suggested prompt and your extracted text.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final compactActions = constraints.maxWidth < 500;
                    final buttonHeight = AppLayoutTokens.buttonHeight;

                    if (compactActions) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          OutlinedButton(
                            onPressed: onContinue,
                            style: OutlinedButton.styleFrom(
                              minimumSize: Size(double.infinity, buttonHeight),
                            ),
                            child: const Text('Continue'),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed: onCopyPromptOnly,
                            icon: const Icon(Icons.copy_all_rounded, size: 18),
                            label: const Text('Copy Prompt Only'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: Size(double.infinity, buttonHeight),
                            ),
                          ),
                          const SizedBox(height: 10),
                          FilledButton.icon(
                            onPressed: onCopyAll,
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            label: const Text('Copy All'),
                            style: FilledButton.styleFrom(
                              minimumSize: Size(double.infinity, buttonHeight),
                            ),
                          ),
                        ],
                      );
                    }

                    return Row(
                      children: [
                        Expanded(
                          flex: 4,
                          child: OutlinedButton(
                            onPressed: onContinue,
                            style: OutlinedButton.styleFrom(
                              minimumSize: Size(double.infinity, buttonHeight),
                            ),
                            child: const Text('Continue'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 6,
                          child: OutlinedButton.icon(
                            onPressed: onCopyPromptOnly,
                            icon: const Icon(Icons.copy_all_rounded, size: 18),
                            label: const Text('Copy Prompt Only'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: Size(double.infinity, buttonHeight),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 4,
                          child: FilledButton.icon(
                            onPressed: onCopyAll,
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            label: const Text('Copy All'),
                            style: FilledButton.styleFrom(
                              minimumSize: Size(double.infinity, buttonHeight),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AnimatedHelpVideoButton extends StatefulWidget {
  const _AnimatedHelpVideoButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_AnimatedHelpVideoButton> createState() =>
      _AnimatedHelpVideoButtonState();
}

class _AnimatedHelpVideoButtonState extends State<_AnimatedHelpVideoButton>
    with SingleTickerProviderStateMixin {
  static const Color _glowColor = Color(0xFFF0932B);

  late final AnimationController _glowController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _glowController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Watch improve-text guide video',
      child: AnimatedBuilder(
        animation: _glowController,
        builder: (context, _) {
          final glowStrength = 0.58 + (_glowController.value * 0.42);
          final scale = 1 + (_glowController.value * 0.05);
          final baseColor = Color.lerp(
            _glowColor,
            const Color(0xFFF6A640),
            0.22,
          );
          return Transform.scale(
            scale: scale,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: widget.onTap,
                child: Ink(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: (baseColor ?? _glowColor).withValues(alpha: 0.95),
                    boxShadow: [
                      BoxShadow(
                        color: _glowColor.withValues(
                          alpha: 0.52 * glowStrength,
                        ),
                        blurRadius: 12 + (7 * glowStrength),
                        spreadRadius: 0.7 + glowStrength,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.help_rounded,
                    size: 20,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ImproveTextHelpVideoDialog extends StatefulWidget {
  const _ImproveTextHelpVideoDialog();

  @override
  State<_ImproveTextHelpVideoDialog> createState() =>
      _ImproveTextHelpVideoDialogState();
}

class _ImproveTextHelpVideoDialogState
    extends State<_ImproveTextHelpVideoDialog> {
  VideoPlayerController? _controller;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isLoading = true;
  bool _isPlaying = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _initializeVideo();
  }

  Future<void> _initializeVideo() async {
    final controller = VideoPlayerController.asset(
      CreateQuizHelpVideoConfig.improveExtractedTextMp4AssetPath,
    );
    _controller = controller;
    controller.addListener(_syncPlaybackState);

    try {
      await controller.initialize();
      if (!mounted) {
        return;
      }
      await controller.setLooping(false);
      await controller.play();
      setState(() {
        _isLoading = false;
        _isPlaying = true;
        _duration = controller.value.duration;
        _position = controller.value.position;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoading = false;
        _errorMessage =
            'The help video could not be loaded right now. Please try again in a moment.';
      });
    }
  }

  void _syncPlaybackState() {
    final controller = _controller;
    if (!mounted || controller == null || _isLoading || _errorMessage != null) {
      return;
    }
    final value = controller.value;
    final nextPosition = value.position;
    final nextDuration = value.duration;
    final nextIsPlaying = value.isPlaying;
    if (nextPosition == _position &&
        nextDuration == _duration &&
        nextIsPlaying == _isPlaying) {
      return;
    }
    setState(() {
      _position = nextPosition;
      _duration = nextDuration;
      _isPlaying = nextIsPlaying;
    });
  }

  Future<void> _togglePlayPause() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
    }
  }

  Future<void> _restartVideo() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }
    await controller.seekTo(Duration.zero);
    await controller.play();
  }

  @override
  void dispose() {
    final controller = _controller;
    if (controller != null) {
      controller.removeListener(_syncPlaybackState);
      controller.dispose();
    }
    super.dispose();
  }

  String _formatDuration(Duration value) {
    final totalSeconds = value.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final controller = _controller;
    const fallbackAspectRatio = 908 / 1920;
    final controllerAspectRatio =
        controller != null && controller.value.isInitialized
        ? controller.value.aspectRatio
        : 0.0;
    final aspectRatio =
        controllerAspectRatio.isFinite && controllerAspectRatio > 0
        ? controllerAspectRatio
        : fallbackAspectRatio;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const dialogMaxWidth = 700.0;
          const dialogHorizontalPadding = 20.0;
          const dialogVerticalPadding = 16.0;
          const minContentWidth = 280.0;
          const estimatedDialogChromeHeight = 260.0;
          final maxDialogHeight = MediaQuery.of(context).size.height * 0.88;
          final availableDialogWidth = math.min(
            constraints.maxWidth,
            dialogMaxWidth,
          );
          final availableContentWidth = math.max(
            0.0,
            availableDialogWidth - (dialogHorizontalPadding * 2),
          );
          final maxVideoHeight = math.max(
            180.0,
            maxDialogHeight - estimatedDialogChromeHeight,
          );
          final videoWidth = math.min(
            availableContentWidth,
            maxVideoHeight * aspectRatio,
          );
          final contentWidth = math.min(
            availableContentWidth,
            math.max(minContentWidth, videoWidth),
          );

          return ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: availableDialogWidth,
              maxHeight: maxDialogHeight,
            ),
            child: SingleChildScrollView(
              child: Center(
                child: SizedBox(
                  width: contentWidth + (dialogHorizontalPadding * 2),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      dialogHorizontalPadding,
                      dialogVerticalPadding,
                      dialogHorizontalPadding,
                      dialogVerticalPadding,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: const Color(
                                  0xFFF0932B,
                                ).withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.ondemand_video_rounded,
                                color: Color(0xFFE47D11),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Improve Text Video Guide',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Close help video',
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Center(
                          child: SizedBox(
                            width: videoWidth,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(18),
                              child: Container(
                                width: double.infinity,
                                color: Colors.black,
                                child: AspectRatio(
                                  aspectRatio: aspectRatio,
                                  child: _isLoading
                                      ? const Center(
                                          child: CircularProgressIndicator(),
                                        )
                                      : _errorMessage != null
                                      ? Padding(
                                          padding: const EdgeInsets.all(18),
                                          child: Center(
                                            child: Text(
                                              _errorMessage!,
                                              textAlign: TextAlign.center,
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    color: Colors.white,
                                                    height: 1.35,
                                                  ),
                                            ),
                                          ),
                                        )
                                      : VideoPlayer(controller!),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (!_isLoading &&
                            _errorMessage == null &&
                            controller != null) ...[
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: VideoProgressIndicator(
                              controller,
                              allowScrubbing: true,
                              colors: VideoProgressColors(
                                playedColor: colorScheme.primary,
                                backgroundColor: colorScheme.outlineVariant
                                    .withValues(alpha: 0.35),
                                bufferedColor: colorScheme.primary.withValues(
                                  alpha: 0.45,
                                ),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 4),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              IconButton(
                                tooltip: 'Replay video',
                                onPressed: _restartVideo,
                                icon: const Icon(Icons.replay_rounded),
                              ),
                              FilledButton.tonalIcon(
                                onPressed: _togglePlayPause,
                                icon: Icon(
                                  _isPlaying
                                      ? Icons.pause_circle_rounded
                                      : Icons.play_circle_rounded,
                                ),
                                label: Text(_isPlaying ? 'Pause' : 'Play'),
                              ),
                              const Spacer(),
                              Text(
                                '${_formatDuration(_position)} / ${_formatDuration(_duration)}',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'This is a template MP4 help video for the Improve extracted text step.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              height: 1.35,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerRight,
                          child: OutlinedButton.icon(
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.check_rounded),
                            label: const Text('Close'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DifficultyChip extends StatelessWidget {
  const _DifficultyChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.locked = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          if (locked) ...[
            const SizedBox(width: 6),
            const Icon(Icons.lock_rounded, size: 14),
          ],
        ],
      ),
      selected: selected,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    );
  }
}

class _QuizTypeOptionTile extends StatelessWidget {
  const _QuizTypeOptionTile({
    super.key,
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
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minHeight: 58),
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
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: selected ? accent : colorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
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
        color: Color.alphaBlend(
          accentColor.withValues(alpha: 0.08),
          theme.colorScheme.surfaceContainerHighest,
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
        border: Border.all(color: AppTheme.successColor, width: 2),
        borderRadius: BorderRadius.circular(AppLayoutTokens.cardRadius),
      ),
      child: child,
    );
  }
}
