import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/models/quiz_type.dart';
import '../../../../core/services/quiz_personalization_service.dart';
import '../../../../core/services/quiz_source_review_service.dart';
import '../../../../core/services/lock_flow_service.dart';
import '../../../../core/services/locked_app_quiz_service.dart';
import '../../../../core/services/native_channel_service.dart';
import '../../../../core/services/onboarding_service.dart';
import '../../../../core/services/evaluation_answer_service.dart';
import '../../../../core/services/quiz_session_service.dart';
import '../../../../core/services/scoped_quiz_selection_service.dart';
import '../../../../core/services/study_file_integrity_service.dart';
import '../../../../core/services/sync_queue_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/layout_tokens.dart';

class QuizUnlockScreen extends StatefulWidget {
  const QuizUnlockScreen({
    super.key,
    required this.packageName,
    this.requiredCorrectAnswers = 3,
    this.onUnlocked,
    this.initialDifficulty,
    this.initialSourceFile,
    this.initialSourceFiles,
    this.initialQuizTypeIds,
    this.initialUnlockIntervalMinutes,
    this.enforceAssignedQuiz = false,
    this.practiceMode = false,
    this.shuffleQuestions = true,
    this.practiceQuizSetTitle,
  });

  final String packageName;
  final int requiredCorrectAnswers;
  final VoidCallback? onUnlocked;
  final String? initialDifficulty;
  final String? initialSourceFile;
  final List<String>? initialSourceFiles;
  final List<String>? initialQuizTypeIds;
  final int? initialUnlockIntervalMinutes;
  final bool enforceAssignedQuiz;
  final bool practiceMode;
  final bool shuffleQuestions;
  final String? practiceQuizSetTitle;

  @override
  State<QuizUnlockScreen> createState() => _QuizUnlockScreenState();
}

class _QuizUnlockScreenState extends State<QuizUnlockScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _db = DatabaseHelper.instance;
  final _sync = SyncQueueService.instance;
  final _unlockMinutesController = TextEditingController();
  final _typedAnswerController = TextEditingController();
  Timer? _sessionPersistDebounce;

  List<QuestionModel> _questions = [];
  List<QuestionModel> _challengeQuestions = [];
  List<StudyFileModel> _availableFiles = [];
  int _correctCount = 0;
  int _questionIndex = 0;
  int? _selectedOption;
  final Set<int> _selectedMultipleOptions = <int>{};
  final Map<int, int> _matchingSelections = <int, int>{};
  bool _flashcardRevealed = false;
  bool? _flashcardRemembered;
  bool _typedAnswerHasContent = false;
  bool _isSubmitting = false;
  bool _isCompletingUnlock = false;
  bool _requestingEmergencyUnlock = false;
  bool _configReady = false;
  String _selectedDifficulty = 'medium';
  String? _selectedSourceFile;
  Set<QuizType> _selectedQuizTypes = <QuizType>{};
  bool _spacedRepetitionMode = false;
  bool _weakTopicFocus = false;
  List<WeakTopicPerformance> _weakTopics = const [];
  String _adaptiveDifficultyHint = '';
  Duration? _emergencyCooldown;
  int _unlockIntervalMinutes = 10;
  final DateTime _sessionStartedAt = DateTime.now();
  final Map<int, Map<String, Object?>> _answerStatesByQuestionKey =
      <int, Map<String, Object?>>{};
  bool _attemptedSessionRestore = false;
  bool _quizSessionRecorded = false;
  LockedAppQuizConfig _lockedQuizConfig = LockedAppQuizConfig.defaultValue;
  LockedAppQuizProgress _lockedQuizProgress = LockedAppQuizProgress.empty;
  LockedAppQuizSelectionResult? _lockedQuizSelection;
  LockedAppQuizScoreSummary _lockedSessionScore =
      LockedAppQuizScoreSummary.empty;
  List<String> _assignedSourceFiles = const <String>[];
  Map<QuizType, int> _assignedQuestionCountByType = const <QuizType, int>{};
  int _requiredCorrectAnswersForSession = 3;

  late final AnimationController _animationController;
  late final Animation<double> _fadeIn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _fadeIn = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeInOut,
    );

    _loadConfigAndQuestions();
    if (!_isPracticeMode) {
      _loadEmergencyCooldown();
      _loadUnlockInterval();
    }
    _refreshAdaptiveSignals();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _animationController.dispose();
    _sessionPersistDebounce?.cancel();
    if (_configReady) {
      unawaited(_persistSessionState());
    }
    _unlockMinutesController.dispose();
    _typedAnswerController.dispose();
    unawaited(_recordQuizSessionIfNeeded());
    super.dispose();
  }

  bool get _isPracticeMode => widget.practiceMode;

  bool get _strictQuestionOnlyMode => true;

  String get _screenTitle =>
      _isPracticeMode ? 'Take a Quiz' : 'Unlock by Studying';

  String get _sessionOrderKey =>
      _isPracticeMode ? (widget.shuffleQuestions ? 'shuffle' : 'ordered') : '';

  String get _sessionStorageKey => _sessionStorageScopedKey;

  List<String> get _requestedSourceFiles {
    final assigned =
        _assignedSourceFiles
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList(growable: false)
          ..sort();
    if (assigned.isNotEmpty) {
      return assigned;
    }
    final requested =
        <String>[
              ...?widget.initialSourceFiles,
              if ((widget.initialSourceFile ?? '').trim().isNotEmpty)
                widget.initialSourceFile!.trim(),
            ]
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList(growable: false)
          ..sort();
    return requested;
  }

  bool get _hasScopedSourceSet =>
      _hasStrictAssignedQuiz || _requestedSourceFiles.isNotEmpty;

  bool get _hasStrictAssignedQuiz => widget.enforceAssignedQuiz;

  int get _requiredCorrectAnswers => _requiredCorrectAnswersForSession <= 0
      ? widget.requiredCorrectAnswers
      : _requiredCorrectAnswersForSession;

  String get _sessionScopeKey {
    final typeIds =
        ((_assignedQuestionCountByType.isNotEmpty
                    ? _assignedQuestionCountByType.keys
                          .map((type) => type.id)
                          .toList(growable: false)
                    : widget.initialQuizTypeIds) ??
                const <String>[])
            .map((value) => value.trim().toLowerCase())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList(growable: false)
          ..sort();
    final typeCounts =
        (_assignedQuestionCountByType.entries.toList(growable: false)
              ..sort((left, right) => left.key.id.compareTo(right.key.id)))
            .map((entry) => '${entry.key.id}:${entry.value}')
            .join(',');

    final parts = <String>[
      widget.packageName.trim().toLowerCase(),
      _sessionOrderKey,
      widget.initialDifficulty?.trim().toLowerCase() ?? '',
      _unlockIntervalMinutes.toString(),
      _isPracticeMode
          ? 'practice'
          : (widget.enforceAssignedQuiz ? 'locked' : 'open'),
      _requestedSourceFiles.join(','),
      typeIds.join(','),
      typeCounts,
    ];
    return base64Url.encode(utf8.encode(parts.join('|')));
  }

  String get _sessionStorageScopedKey =>
      'quiz_unlock_session_$_sessionScopeKey';

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _persistSessionState();
    }
  }

  void _scheduleSessionPersist() {
    if (!_configReady) {
      return;
    }
    _sessionPersistDebounce?.cancel();
    _sessionPersistDebounce = Timer(const Duration(milliseconds: 260), () {
      _sessionPersistDebounce = null;
      unawaited(_persistSessionState());
    });
  }

  void _handleTypedAnswerChanged(String value) {
    final nextHasContent = value.trim().isNotEmpty;
    if (_typedAnswerHasContent != nextHasContent && mounted) {
      setState(() => _typedAnswerHasContent = nextHasContent);
    }
    _scheduleSessionPersist();
  }

  Future<Map<String, dynamic>?> _readSessionState() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_sessionStorageKey);
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<void> _persistSessionState() async {
    if (!_configReady) {
      return;
    }

    final payload = <String, Object?>{
      'difficulty': _selectedDifficulty,
      'selected_source_file': _selectedSourceFile,
      'selected_quiz_type_ids': _selectedQuizTypes
          .map((e) => e.id)
          .toList(growable: false),
      'unlock_interval_minutes': _unlockIntervalMinutes,
      'question_index': _questionIndex,
      'correct_count': _correctCount,
      'selected_option': _selectedOption,
      'selected_multiple_options': _selectedMultipleOptions.toList(
        growable: false,
      )..sort(),
      'matching_selections': {
        for (final entry in _matchingSelections.entries)
          entry.key.toString(): entry.value,
      },
      'typed_answer_text': _typedAnswerController.text,
      'flashcard_revealed': _flashcardRevealed,
      'flashcard_remembered': _flashcardRemembered,
      'challenge_question_ids': _challengeQuestions
          .map((q) => q.id)
          .whereType<int>()
          .toList(growable: false),
      'answer_states': {
        for (final entry in _answerStatesByQuestionKey.entries)
          entry.key.toString(): entry.value,
      },
      'answer_selections': {
        for (final entry in _answerStatesByQuestionKey.entries)
          if (entry.value['selected_index'] is int)
            entry.key.toString(): entry.value['selected_index'],
      },
      'saved_at': DateTime.now().toIso8601String(),
    };

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sessionStorageKey, jsonEncode(payload));
  }

  Future<void> _clearSessionState() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sessionStorageKey);
  }

  Future<void> _loadUnlockInterval() async {
    if (_isPracticeMode) {
      return;
    }
    final initialMinutes = widget.initialUnlockIntervalMinutes?.clamp(1, 240);
    if (initialMinutes != null) {
      if (!mounted) {
        return;
      }
      setState(() => _unlockIntervalMinutes = initialMinutes);
      _unlockMinutesController.text = initialMinutes.toString();
      return;
    }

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
          content: Text('Enter a valid interval from 1 to 240 minutes.'),
        ),
      );
      _unlockMinutesController.text = _unlockIntervalMinutes.toString();
      return;
    }
    _applyUnlockInterval(parsed);
    await LockFlowService.setUnlockIntervalMinutes(parsed);
  }

  Future<void> _loadEmergencyCooldown() async {
    if (_isPracticeMode) {
      return;
    }
    final cooldown = await LockFlowService.emergencyUnlockCooldownRemaining();
    if (!mounted) {
      return;
    }
    setState(() => _emergencyCooldown = cooldown);
  }

  Future<void> _loadConfigAndQuestions() async {
    if (_hasStrictAssignedQuiz && !_isPracticeMode) {
      final lockedConfig = await LockedAppQuizService.loadConfig(
        widget.packageName,
      );
      final lockedProgress = await LockedAppQuizService.loadProgress(
        widget.packageName,
      );
      _lockedQuizConfig = lockedConfig;
      _lockedQuizProgress = lockedProgress;
      _assignedSourceFiles = lockedConfig.sourceFileNames;
      _assignedQuestionCountByType = lockedConfig.questionCountByType;
      _requiredCorrectAnswersForSession = lockedConfig.requiredCorrectAnswers;
      _unlockIntervalMinutes = lockedConfig.relockIntervalMinutes;
    } else {
      _requiredCorrectAnswersForSession = widget.requiredCorrectAnswers;
    }

    final files = await _db.getStudyFiles();
    final progress = await OnboardingService.getProgress();
    final persisted = await _readSessionState();
    final isFirstTimeUser =
        !progress.uploaded && !progress.generated && !progress.unlocked;
    if (!mounted) {
      return;
    }

    final persistedDifficulty = (persisted?['difficulty'] as String?)
        ?.trim()
        .toLowerCase();
    final persistedSourceFile = (persisted?['selected_source_file'] as String?)
        ?.trim();
    final persistedTypeIds =
        (persisted?['selected_quiz_type_ids'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
    final persistedUnlockMinutes =
        (persisted?['unlock_interval_minutes'] as num?)?.toInt();
    final requestedSourceFiles = _requestedSourceFiles.toSet();
    final initialRequestedQuizTypes =
        ((_assignedQuestionCountByType.isNotEmpty
                    ? _assignedQuestionCountByType.keys
                          .map((type) => type.id)
                          .toList(growable: false)
                    : widget.initialQuizTypeIds) ??
                const <String>[])
            .map(QuizTypeX.fromId)
            .whereType<QuizType>()
            .where((type) => studyQuizTypes().contains(type))
            .toSet();
    final initialSourceFile = (widget.initialSourceFile ?? '').trim().isEmpty
        ? null
        : widget.initialSourceFile!.trim();
    final canUsePersistedSource =
        persistedSourceFile != null &&
        persistedSourceFile.isNotEmpty &&
        (requestedSourceFiles.isEmpty ||
            requestedSourceFiles.contains(persistedSourceFile));
    final defaultSourceFile = canUsePersistedSource
        ? persistedSourceFile
        : requestedSourceFiles.length == 1
        ? requestedSourceFiles.first
        : (initialSourceFile != null &&
              (requestedSourceFiles.isEmpty ||
                  requestedSourceFiles.contains(initialSourceFile)))
        ? initialSourceFile
        : null;
    final sanitizedSourceFile =
        StudyFileIntegrityService.sanitizeSelectedFileName(
          defaultSourceFile,
          availableFiles: files,
          allowedFileNames: requestedSourceFiles,
        );
    final initialUnlockMinutes = widget.initialUnlockIntervalMinutes?.clamp(
      1,
      240,
    );

    setState(() {
      _availableFiles = files;
      _selectedDifficulty =
          persistedDifficulty ??
          (widget.initialDifficulty ?? 'medium').toLowerCase();
      _selectedSourceFile = sanitizedSourceFile;
      _selectedQuizTypes = initialRequestedQuizTypes.isNotEmpty
          ? Set<QuizType>.from(initialRequestedQuizTypes)
          : isFirstTimeUser
          ? <QuizType>{}
          : Set<QuizType>.from(allQuizTypes());

      if (persistedTypeIds.isNotEmpty) {
        final restored = persistedTypeIds
            .map(QuizTypeX.fromId)
            .whereType<QuizType>()
            .where((type) => studyQuizTypes().contains(type))
            .toSet();
        if (restored.isNotEmpty) {
          _selectedQuizTypes = restored;
        }
      }

      _unlockIntervalMinutes =
          persistedUnlockMinutes?.clamp(1, 240) ??
          initialUnlockMinutes ??
          _unlockIntervalMinutes;
      _requiredCorrectAnswersForSession = _requiredCorrectAnswers.clamp(
        1,
        math.max(
          1,
          _assignedQuestionCountByType.values.fold<int>(
            0,
            (sum, value) => sum + value,
          ),
        ),
      );

      _configReady = true;
    });
    _unlockMinutesController.text = _unlockIntervalMinutes.toString();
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

  Future<List<QuestionModel>> _loadScopedSourceQuestions(
    List<String> sourceFiles,
  ) async {
    if (sourceFiles.isEmpty) {
      return const <QuestionModel>[];
    }
    return _db.getQuestionsBySourceFiles(sourceFiles);
  }

  List<String> _effectiveScopedSourceFiles() {
    if (_selectedSourceFile != null &&
        _selectedSourceFile!.trim().isNotEmpty &&
        (_requestedSourceFiles.isEmpty ||
            _requestedSourceFiles.contains(_selectedSourceFile))) {
      return <String>[_selectedSourceFile!.trim()];
    }
    if (_requestedSourceFiles.isNotEmpty) {
      return _requestedSourceFiles;
    }
    if (_hasStrictAssignedQuiz) {
      return _availableFiles
          .map((file) => file.fileName.trim())
          .where((value) => value.isNotEmpty)
          .toSet()
          .toList(growable: false)
        ..sort();
    }
    return const <String>[];
  }

  Map<QuizType, int> _effectiveLockedQuestionTargets(
    Set<QuizType> selectedTypes,
  ) {
    if (_assignedQuestionCountByType.isNotEmpty) {
      return {
        for (final entry in _assignedQuestionCountByType.entries)
          if (selectedTypes.contains(entry.key) && entry.value > 0)
            entry.key: entry.value,
      };
    }
    if (selectedTypes.isEmpty) {
      return const <QuizType, int>{};
    }
    if (selectedTypes.length == 1) {
      return {selectedTypes.first: math.max(1, _requiredCorrectAnswers)};
    }
    return {
      for (final type in selectedTypes)
        if (studyQuizTypes().contains(type)) type: 1,
    };
  }

  List<QuestionModel> _prepareChallengeQuestions(
    List<QuestionModel> questions,
  ) {
    return QuizSessionService.prepareChallengeQuestions(
      questions: questions,
      practiceMode: _isPracticeMode,
      shuffleQuestions: widget.shuffleQuestions,
      maxQuestionCount: !_isPracticeMode && widget.requiredCorrectAnswers > 0
          ? widget.requiredCorrectAnswers
          : null,
    );
  }

  Future<void> _loadQuestions() async {
    final effectiveDifficulty = _selectedDifficulty == 'exact'
        ? 'exact'
        : (_adaptiveDifficultyHint.isEmpty
              ? _selectedDifficulty
              : _adaptiveDifficultyHint);
    final selectedTypes = _selectedQuizTypes.isEmpty
        ? allQuizTypes()
        : _selectedQuizTypes;
    List<QuestionModel> questions;
    LockedAppQuizSelectionResult? lockedSelection;

    if (_hasScopedSourceSet) {
      final effectiveSourceFiles = _effectiveScopedSourceFiles();
      final scopedQuestions = await _loadScopedSourceQuestions(
        effectiveSourceFiles,
      );
      final selection = ScopedQuizSelectionService.selectQuestions(
        candidates: scopedQuestions,
        selectedQuizTypes: selectedTypes,
        preferredDifficulty: effectiveDifficulty,
        enforceQuizTypes: _hasStrictAssignedQuiz,
      );
      questions = selection.questions;
      if (mounted) {
        setState(() {
          if (selection.usedQuizTypeFallback &&
              !_hasStrictAssignedQuiz &&
              selection.appliedQuizTypes.isNotEmpty) {
            _selectedQuizTypes = selection.appliedQuizTypes;
          }
          if (selection.usedDifficultyFallback &&
              selection.appliedDifficulty.isNotEmpty) {
            _selectedDifficulty = selection.appliedDifficulty;
          }
        });
      }
      if (_hasStrictAssignedQuiz && !_isPracticeMode) {
        final requestedCounts = _effectiveLockedQuestionTargets(selectedTypes);
        final effectiveConfig = LockedAppQuizService.clampConfigToAvailability(
          config: _lockedQuizConfig.copyWith(
            quizTypeIds: requestedCounts.keys.map((type) => type.id).toList(),
            questionCountByType: requestedCounts,
          ),
          availableCounts: LockedAppQuizService.availableCountsByType(
            questions,
            quizTypes: requestedCounts.keys,
          ),
        );
        lockedSelection = LockedAppQuizService.selectQuestions(
          questions: questions,
          config: effectiveConfig,
          masteredQuestionKeys: _lockedQuizProgress.masteredQuestionKeys,
          shuffleQuestions: widget.shuffleQuestions,
        );
        _lockedQuizConfig = effectiveConfig;
      }
    } else {
      final rawQuestions = await _db.getQuestions(
        difficulty: effectiveDifficulty,
        sourceFile: _selectedSourceFile,
      );
      questions = rawQuestions
          .where((q) => selectedTypes.any((type) => matchesQuizType(q, type)))
          .toList();
    }

    if (_weakTopicFocus) {
      questions = QuizPersonalizationService.filterWeakTopicQuestions(
        questions,
        _weakTopics,
      );
    }
    if (_spacedRepetitionMode) {
      questions = await QuizPersonalizationService.sortForSpacedRepetition(
        questions,
      );
    }

    if (!mounted) {
      return;
    }

    final picked =
        lockedSelection?.questions ?? _prepareChallengeQuestions(questions);

    List<QuestionModel> nextChallengeQuestions = picked;
    var nextQuestionIndex = 0;
    var nextCorrectCount = 0;
    int? nextSelectedOption;
    final nextSelectedMultipleOptions = <int>{};
    final nextMatchingSelections = <int, int>{};
    var nextFlashcardRevealed = false;
    bool? nextFlashcardRemembered;
    var nextTypedAnswer = '';
    var nextAnswerStates = <int, Map<String, Object?>>{};

    if (!_attemptedSessionRestore) {
      _attemptedSessionRestore = true;
      final persisted = await _readSessionState();
      final savedChallengeIds =
          (persisted?['challenge_question_ids'] as List<dynamic>? ?? const [])
              .map((e) => (e as num?)?.toInt())
              .whereType<int>()
              .toList(growable: false);

      if (savedChallengeIds.isNotEmpty) {
        final byId = {
          for (final q in picked)
            if (q.id != null) q.id!: q,
        };
        final restored = <QuestionModel>[];
        for (final id in savedChallengeIds) {
          final q = byId[id];
          if (q != null) {
            restored.add(q);
          }
        }
        if (restored.isNotEmpty) {
          nextChallengeQuestions = restored;
          final savedIndex =
              (persisted?['question_index'] as num?)?.toInt() ?? 0;
          final savedCorrect =
              (persisted?['correct_count'] as num?)?.toInt() ?? 0;
          final savedSelected = (persisted?['selected_option'] as num?)
              ?.toInt();
          final savedMultiple =
              (persisted?['selected_multiple_options'] as List<dynamic>? ??
                      const <dynamic>[])
                  .map((value) => (value as num?)?.toInt())
                  .whereType<int>()
                  .where((value) => value >= 0 && value <= 3)
                  .toSet();
          final savedFlashcardRevealed =
              persisted?['flashcard_revealed'] as bool? ?? false;
          final savedFlashcardRemembered =
              persisted?['flashcard_remembered'] as bool?;
          final savedTypedAnswer =
              (persisted?['typed_answer_text'] as String?) ?? '';
          final rawMatchingSelections = persisted?['matching_selections'];

          nextQuestionIndex = savedIndex.clamp(0, restored.length - 1);
          nextCorrectCount = savedCorrect.clamp(0, restored.length);
          nextSelectedOption =
              (savedSelected != null &&
                  savedSelected >= 0 &&
                  savedSelected <= 3)
              ? savedSelected
              : null;
          nextSelectedMultipleOptions.addAll(savedMultiple);
          nextFlashcardRevealed = savedFlashcardRevealed;
          nextFlashcardRemembered = savedFlashcardRemembered;
          nextTypedAnswer = savedTypedAnswer;
          if (rawMatchingSelections is Map) {
            for (final entry in rawMatchingSelections.entries) {
              final left = int.tryParse('${entry.key}');
              final right = (entry.value as num?)?.toInt();
              if (left != null && right != null && left >= 0 && right >= 0) {
                nextMatchingSelections[left] = right;
              }
            }
          }

          final rawStates = persisted?['answer_states'];
          if (rawStates is Map) {
            nextAnswerStates = {
              for (final entry in rawStates.entries)
                if (int.tryParse('${entry.key}') != null && entry.value is Map)
                  int.parse('${entry.key}'): Map<String, Object?>.from(
                    entry.value as Map,
                  ),
            };
          } else {
            final rawAnswers = persisted?['answer_selections'];
            if (rawAnswers is Map) {
              nextAnswerStates = {
                for (final entry in rawAnswers.entries)
                  if (int.tryParse('${entry.key}') != null &&
                      (entry.value as num?)?.toInt() != null)
                    int.parse('${entry.key}'): <String, Object?>{
                      'selected_index': (entry.value as num).toInt(),
                      'is_correct': false,
                    },
              };
            }
          }
        }
      }
    }

    setState(() {
      _questions = questions;
      _challengeQuestions = nextChallengeQuestions;
      _correctCount = nextCorrectCount;
      _questionIndex = nextQuestionIndex;
      _selectedOption = nextSelectedOption;
      _selectedMultipleOptions
        ..clear()
        ..addAll(nextSelectedMultipleOptions);
      _matchingSelections
        ..clear()
        ..addAll(nextMatchingSelections);
      _flashcardRevealed = nextFlashcardRevealed;
      _flashcardRemembered = nextFlashcardRemembered;
      _typedAnswerHasContent = nextTypedAnswer.trim().isNotEmpty;
      _isSubmitting = false;
      _answerStatesByQuestionKey
        ..clear()
        ..addAll(nextAnswerStates);
      _lockedQuizSelection = lockedSelection;
    });
    _typedAnswerController.text = nextTypedAnswer;
    _lockedSessionScore = _buildLockedSessionScoreSummary(
      nextChallengeQuestions,
      nextAnswerStates,
    );

    await _persistSessionState();

    _animationController.forward(from: 0);
  }

  void _startNewRound() {
    if (_hasStrictAssignedQuiz && !_isPracticeMode) {
      _attemptedSessionRestore = false;
      unawaited(_clearSessionState().then((_) => _loadQuestions()));
      return;
    }
    final next = _prepareChallengeQuestions(_questions);
    setState(() {
      _challengeQuestions = next;
      _correctCount = 0;
      _questionIndex = 0;
      _selectedOption = null;
      _selectedMultipleOptions.clear();
      _matchingSelections.clear();
      _flashcardRevealed = false;
      _flashcardRemembered = null;
      _typedAnswerHasContent = false;
      _isSubmitting = false;
      _isCompletingUnlock = false;
      _answerStatesByQuestionKey.clear();
      _lockedSessionScore = LockedAppQuizScoreSummary.empty;
    });
    _typedAnswerController.clear();
    _scheduleSessionPersist();
    _animationController.forward(from: 0);
  }

  int _questionKey(QuestionModel question, int index) {
    return question.id ?? (question.noteId * 100000 + index);
  }

  LockedAppQuizScoreSummary _buildLockedSessionScoreSummary(
    List<QuestionModel> questions,
    Map<int, Map<String, Object?>> answerStates,
  ) {
    var summary = LockedAppQuizScoreSummary.empty;
    for (var index = 0; index < questions.length; index++) {
      final question = questions[index];
      final state = answerStates[_questionKey(question, index)];
      final isCorrect = state?['is_correct'] == true;
      if (state == null) {
        continue;
      }
      summary = summary.recordAttempt(
        type: _quizTypeFor(question),
        isCorrect: isCorrect,
      );
    }
    return summary;
  }

  List<StudyFileModel> _linkedReviewSourceFiles(QuestionModel currentQuestion) {
    return QuizSourceReviewService.resolveLinkedFiles(
      availableFiles: _availableFiles,
      challengeQuestions: _challengeQuestions,
      selectedSourceFile: _selectedSourceFile,
      requestedSourceFiles: _requestedSourceFiles,
      currentQuestionSourceFile: currentQuestion.sourceFile,
    );
  }

  List<StudyFileModel> get _effectiveAvailableFiles {
    if (!_hasScopedSourceSet) {
      return StudyFileIntegrityService.deduplicateFiles(_availableFiles);
    }
    return StudyFileIntegrityService.filterFiles(
      _availableFiles,
      _requestedSourceFiles,
    );
  }

  String get _sourceScopeLabel {
    final practiceLabel = widget.practiceQuizSetTitle?.trim();
    if (_isPracticeMode && practiceLabel != null && practiceLabel.isNotEmpty) {
      return practiceLabel;
    }
    if (_selectedSourceFile != null && _selectedSourceFile!.trim().isNotEmpty) {
      return _selectedSourceFile!;
    }
    if (!_hasScopedSourceSet) {
      return 'All sources';
    }
    if (_requestedSourceFiles.length == 1) {
      return _requestedSourceFiles.first;
    }
    return '${_requestedSourceFiles.length} assigned source sets';
  }

  String get _emptyStateMessage {
    if (_isPracticeMode) {
      return 'This quiz set does not have any questions ready yet.';
    }
    if (_hasStrictAssignedQuiz) {
      return 'No questions are available in the assigned quiz yet.';
    }
    if (_hasScopedSourceSet) {
      return 'No questions matched this quiz set. The app stayed inside the selected source set.';
    }
    return 'No questions found for the selected source, difficulty, and quiz type.';
  }

  String get _orderModeLabel =>
      widget.shuffleQuestions ? 'Random / Shuffled' : 'In Order';

  QuizType _quizTypeFor(QuestionModel question) => inferQuizType(question);

  List<int> _normalizedIndices(Iterable<int> values, int optionCount) {
    final normalized =
        values
            .where((value) => value >= 0 && value < optionCount)
            .toSet()
            .toList(growable: false)
          ..sort();
    return normalized;
  }

  bool _sameIndices(Set<int> left, Set<int> right) {
    if (left.length != right.length) {
      return false;
    }
    for (final value in left) {
      if (!right.contains(value)) {
        return false;
      }
    }
    return true;
  }

  List<int> _visibleOptionIndices(QuestionModel question) {
    final indices = <int>[];
    for (var i = 0; i < question.options.length; i++) {
      if (question.options[i].trim().isNotEmpty) {
        indices.add(i);
      }
    }
    return indices;
  }

  String _optionLabel(QuestionModel question, int index) {
    return '${String.fromCharCode(65 + index)}. ${question.options[index]}';
  }

  String _optionText(QuestionModel question, int index) {
    if (index < 0 || index >= question.options.length) {
      return '';
    }
    return question.options[index].trim();
  }

  bool _matchesTypedAnswer(String input, List<String> acceptableAnswers) {
    return EvaluationAnswerService.matchesTypedAnswer(input, acceptableAnswers);
  }

  ({bool isCorrect, List<String> matchedKeywords}) _scoreEvaluationAnswer(
    QuestionModel question,
    String response,
  ) {
    final score = EvaluationAnswerService.scoreEvaluationAnswer(
      response: response,
      referenceAnswer: question.evaluationReferenceAnswer ?? '',
      expectedKeywords: question.evaluationKeywords,
    );
    return (isCorrect: score.isCorrect, matchedKeywords: score.matchedKeywords);
  }

  String _formatMatchingPairsFromMap(
    QuestionModel question,
    Map<int, int> mapping,
  ) {
    final leftItems = question.matchingLeftItems;
    final rightItems = question.matchingRightItems;
    final parts = <String>[];
    for (var i = 0; i < leftItems.length; i++) {
      final selected = mapping[i];
      if (selected == null || selected < 0 || selected >= rightItems.length) {
        continue;
      }
      parts.add('${leftItems[i]} -> ${rightItems[selected]}');
    }
    return parts.isEmpty ? 'Not answered yet' : parts.join(', ');
  }

  String _formatMatchingPairs(QuestionModel question) {
    final pairs = question.matchingPairs;
    if (pairs.isEmpty) {
      return 'Not answered yet';
    }
    return pairs
        .map((pair) => '${pair['left']} -> ${pair['right']}')
        .join(', ');
  }

  String _formatOptionSelections(
    QuestionModel question,
    Iterable<int> indices,
  ) {
    final normalized = _normalizedIndices(indices, question.options.length);
    if (normalized.isEmpty) {
      return 'Not answered yet';
    }
    return normalized.map((index) => _optionLabel(question, index)).join(', ');
  }

  String _flashcardFrontFor(QuestionModel question) {
    final explicit = question.flashcardFront?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    return question.question
        .replaceFirst(RegExp(r'^Flashcard:\s*', caseSensitive: false), '')
        .trim();
  }

  String _flashcardBackFor(QuestionModel question) {
    final explicit = question.flashcardBack?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    return question.options[question.correctIndex].trim();
  }

  String _correctAnswerText(QuestionModel question) {
    switch (_quizTypeFor(question)) {
      case QuizType.flashcard:
        return _flashcardBackFor(question);
      case QuizType.multipleResponse:
        return _formatOptionSelections(question, question.correctIndices);
      case QuizType.fillInTheBlanks:
        return question.acceptableAnswers.join(', ');
      case QuizType.evaluation:
        return question.evaluationReferenceAnswer?.trim().isNotEmpty == true
            ? question.evaluationReferenceAnswer!.trim()
            : 'Review the source explanation.';
      case QuizType.matching:
        return _formatMatchingPairs(question);
      default:
        return _optionText(question, question.correctIndex);
    }
  }

  Map<String, Object?>? _answerStateForQuestion(
    QuestionModel question,
    int index,
  ) {
    return _answerStatesByQuestionKey[_questionKey(question, index)];
  }

  bool _answerStateIsCorrect(Map<String, Object?>? state) {
    return state?['is_correct'] == true;
  }

  bool _answerStateAwaitingNext(Map<String, Object?>? state) {
    return state?['awaiting_next'] == true;
  }

  bool _shouldRequireManualNextReview(QuestionModel question, bool isCorrect) {
    return QuizSessionService.shouldRequireManualNextReview(
      quizType: _quizTypeFor(question),
      isCorrect: isCorrect,
    );
  }

  bool get _currentQuestionAwaitingNext {
    if (_questionIndex < 0 || _questionIndex >= _challengeQuestions.length) {
      return false;
    }
    final current = _challengeQuestions[_questionIndex];
    return _answerStateAwaitingNext(
      _answerStateForQuestion(current, _questionIndex),
    );
  }

  String _displayCorrectAnswerLabel(QuestionModel question) {
    final answer = _correctAnswerText(question);
    switch (_quizTypeFor(question)) {
      case QuizType.multipleChoice:
      case QuizType.identification:
        return '${String.fromCharCode(65 + question.correctIndex)}. $answer';
      default:
        return answer;
    }
  }

  Future<void> _advanceAfterAnswerReview() async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length) {
      return;
    }

    final reachedEnd = _questionIndex + 1 >= _challengeQuestions.length;

    setState(() {
      if (!reachedEnd) {
        _questionIndex += 1;
      }
      _clearCurrentInteractionState();
      _isSubmitting = false;
    });
    await _persistSessionState();

    if (reachedEnd) {
      await _handleRoundCompleted();
      return;
    }

    _animationController.forward(from: 0);
  }

  String _reviewSelectedAnswerLabel(QuestionModel question, int index) {
    final state = _answerStatesByQuestionKey[_questionKey(question, index)];
    if (state == null) {
      return 'Not answered yet';
    }

    switch (_quizTypeFor(question)) {
      case QuizType.flashcard:
        final remembered = state['flashcard_remembered'] as bool? ?? false;
        return remembered ? 'I remembered it' : 'Marked for review';
      case QuizType.multipleResponse:
        final raw = state['selected_indices'];
        final indices = raw is List
            ? raw
                  .map((value) => value is num ? value.toInt() : null)
                  .whereType<int>()
                  .toList(growable: false)
            : const <int>[];
        return _formatOptionSelections(question, indices);
      case QuizType.fillInTheBlanks:
      case QuizType.evaluation:
        final typed = (state['typed_answer'] as String?)?.trim() ?? '';
        return typed.isEmpty ? 'Not answered yet' : typed;
      case QuizType.matching:
        final rawSelections = state['matching_selections'];
        if (rawSelections is! Map) {
          return 'Not answered yet';
        }
        final selections = <int, int>{};
        for (final entry in rawSelections.entries) {
          final left = int.tryParse('${entry.key}');
          final right = (entry.value as num?)?.toInt();
          if (left != null && right != null) {
            selections[left] = right;
          }
        }
        return _formatMatchingPairsFromMap(question, selections);
      case QuizType.trueFalse:
        final selected = (state['selected_index'] as num?)?.toInt();
        if (selected == null) {
          return 'Not answered yet';
        }
        return _optionText(question, selected);
      default:
        final selected = (state['selected_index'] as num?)?.toInt();
        if (selected == null ||
            selected < 0 ||
            selected >= question.options.length) {
          return 'Not answered yet';
        }
        return _optionLabel(question, selected);
    }
  }

  Future<void> _openExtractedTextReview(QuestionModel currentQuestion) async {
    final linkedFiles = _linkedReviewSourceFiles(currentQuestion);
    if (linkedFiles.isEmpty) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No extracted text is linked to this quiz yet.'),
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) {
        return _ExtractedTextReviewSheet(
          sourceFiles: linkedFiles,
          initialSourceFileName:
              currentQuestion.sourceFile ?? _selectedSourceFile,
          questionText: currentQuestion.question,
          correctAnswerText: _correctAnswerText(currentQuestion),
        );
      },
    );
  }

  Future<bool> _askTryAgain() async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: const Text('All questions answered'),
          content: Text(
            'You got $_correctCount of ${_challengeQuestions.length} correct. Try again?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('No'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Try again'),
            ),
          ],
        );
      },
    );
    return result == true;
  }

  Future<void> _showPracticeResults() async {
    final totalQuestions = _challengeQuestions.length;
    final wrongAnswers = math.max(0, totalQuestions - _correctCount);
    final scorePercent = totalQuestions == 0
        ? 0
        : ((_correctCount / totalQuestions) * 100).round();

    final retry = await showModalBottomSheet<bool>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) {
        return _PracticeQuizResultSheet(
          quizSetTitle: _sourceScopeLabel,
          orderLabel: _orderModeLabel,
          totalQuestions: totalQuestions,
          correctAnswers: _correctCount,
          wrongAnswers: wrongAnswers,
          scorePercent: scorePercent,
        );
      },
    );

    if (!mounted) {
      return;
    }

    if (retry == true) {
      _startNewRound();
      return;
    }

    await _clearSessionState();
    Navigator.of(context).pop(true);
  }

  Future<void> _completeSuccessfulUnlock() async {
    final canUseExhaustedUnlock =
        _hasStrictAssignedQuiz &&
        !_isPracticeMode &&
        (_lockedQuizSelection?.allConfiguredQuestionsExhausted ?? false);
    final providedCorrectAnswers =
        canUseExhaustedUnlock && _correctCount < _requiredCorrectAnswers
        ? _requiredCorrectAnswers
        : _correctCount;
    setState(() => _isCompletingUnlock = true);
    final unlocked = await LockFlowService.completeUnlock(
      packageName: widget.packageName,
      requiredCorrectAnswers: _requiredCorrectAnswers,
      providedCorrectAnswers: providedCorrectAnswers,
      temporaryUnlockMinutes: _unlockIntervalMinutes,
    );
    if (!mounted) {
      return;
    }
    if (!unlocked) {
      setState(() {
        _isCompletingUnlock = false;
        _isSubmitting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unlock is already being processed. Please wait.'),
        ),
      );
      return;
    }
    widget.onUnlocked?.call();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Unlocked for $_unlockIntervalMinutes minutes.')),
    );
    await _recordQuizSessionIfNeeded();
    await _clearSessionState();
    final resumedTargetApp = await _launchUnlockedTargetAppIfNeeded();
    if (!resumedTargetApp && _shouldAttemptTargetLaunch && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Unlocked, but ${widget.packageName} could not be opened automatically.',
          ),
        ),
      );
    }
    Navigator.of(context).pop(true);
  }

  Future<bool> _showLockedRoundResults({required bool passed}) async {
    final roundSummary = _lockedSessionScore;
    final overallSummary = _lockedQuizProgress.overallScore;
    final action = await showModalBottomSheet<bool>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) {
        return _LockedQuizResultSheet(
          packageName: widget.packageName,
          totalQuestions: _challengeQuestions.length,
          requiredCorrectAnswers: _requiredCorrectAnswers,
          roundSummary: roundSummary,
          overallSummary: overallSummary,
          passed: passed,
        );
      },
    );
    return action == true;
  }

  Future<void> _handleRoundCompleted() async {
    final required = _requiredCorrectAnswers <= 0 ? 1 : _requiredCorrectAnswers;
    final passed = _correctCount >= required;

    if (_hasStrictAssignedQuiz && !_isPracticeMode) {
      final continueAction = await _showLockedRoundResults(passed: passed);
      if (!mounted) {
        return;
      }
      if (passed) {
        if (continueAction) {
          await _completeSuccessfulUnlock();
        }
        return;
      }
      if (continueAction) {
        _startNewRound();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Not enough correct answers yet. Start another round.'),
        ),
      );
      _startNewRound();
      return;
    }

    switch (QuizSessionService.completionAction(
      practiceMode: _isPracticeMode,
      passed: passed,
    )) {
      case QuizRoundCompletionAction.showPracticeResults:
        await _showPracticeResults();
        return;
      case QuizRoundCompletionAction.unlock:
        await _completeSuccessfulUnlock();
        return;
      case QuizRoundCompletionAction.offerRetry:
        final retry = await _askTryAgain();
        if (!mounted) {
          return;
        }
        if (retry) {
          _startNewRound();
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Not enough correct answers yet. Start another round.',
            ),
          ),
        );
        _startNewRound();
        return;
    }
  }

  void _clearCurrentInteractionState() {
    _selectedOption = null;
    _selectedMultipleOptions.clear();
    _matchingSelections.clear();
    _typedAnswerController.clear();
    _typedAnswerHasContent = false;
    _flashcardRevealed = false;
    _flashcardRemembered = null;
  }

  Future<void> _recordAnswerOutcome({
    required QuestionModel current,
    required Map<String, Object?> answerState,
    required bool isCorrect,
    required bool requireManualAdvance,
  }) async {
    final questionKey = _questionKey(current, _questionIndex);
    final normalizedAnswerState = <String, Object?>{
      ...answerState,
      'is_correct': isCorrect,
      'awaiting_next': requireManualAdvance,
    };
    if (mounted) {
      setState(() {
        _answerStatesByQuestionKey[questionKey] = normalizedAnswerState;
        _lockedSessionScore = _buildLockedSessionScoreSummary(
          _challengeQuestions,
          _answerStatesByQuestionKey,
        );
      });
    } else {
      _answerStatesByQuestionKey[questionKey] = normalizedAnswerState;
      _lockedSessionScore = _buildLockedSessionScoreSummary(
        _challengeQuestions,
        _answerStatesByQuestionKey,
      );
    }
    await _persistSessionState();

    await _db.recordStudyStat(correct: isCorrect);
    await _db.recordStudyAttempt(
      correct: isCorrect,
      difficulty: current.difficulty,
      sourceFile: current.sourceFile,
    );
    await QuizPersonalizationService.recordAttempt(
      question: current,
      quizType: _quizTypeFor(current),
      correct: isCorrect,
      answerState: normalizedAnswerState,
    );
    if (_hasStrictAssignedQuiz && !_isPracticeMode) {
      await LockedAppQuizService.recordAnswer(
        packageName: widget.packageName,
        question: current,
        isCorrect: isCorrect,
      );
      _lockedQuizProgress = await LockedAppQuizService.loadProgress(
        widget.packageName,
      );
    }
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
    final reachedEnd = _questionIndex + 1 >= _challengeQuestions.length;

    if (!mounted) {
      return;
    }

    if (requireManualAdvance) {
      setState(() => _isSubmitting = false);
      await _persistSessionState();
      return;
    }

    await Future<void>.delayed(const Duration(milliseconds: 450));

    setState(() {
      if (isCorrect) {
        _correctCount += 1;
      }
      if (!reachedEnd) {
        _questionIndex += 1;
      }
      _clearCurrentInteractionState();
      _isSubmitting = false;
    });
    await _persistSessionState();

    if (reachedEnd) {
      await _handleRoundCompleted();
      return;
    }

    if (isCorrect) {
      _animationController.forward(from: 0);
    }
  }

  Future<void> _answerSingleChoice(int selected) async {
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

    await _recordAnswerOutcome(
      current: current,
      isCorrect: isCorrect,
      requireManualAdvance: _shouldRequireManualNextReview(current, isCorrect),
      answerState: <String, Object?>{
        'question_type': _quizTypeFor(current).id,
        'selected_index': selected,
        'is_correct': isCorrect,
      },
    );
  }

  Future<void> _submitTypedAnswer() async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length) {
      return;
    }

    final response = _typedAnswerController.text.trim();
    if (response.isEmpty) {
      return;
    }

    final current = _challengeQuestions[_questionIndex];
    final type = _quizTypeFor(current);
    bool isCorrect;
    late final Map<String, Object?> answerState;

    if (type == QuizType.fillInTheBlanks) {
      isCorrect = _matchesTypedAnswer(response, current.acceptableAnswers);
      answerState = <String, Object?>{
        'question_type': type.id,
        'typed_answer': response,
        'acceptable_answers': current.acceptableAnswers,
        'is_correct': isCorrect,
      };
    } else if (type == QuizType.evaluation) {
      final score = _scoreEvaluationAnswer(current, response);
      isCorrect = score.isCorrect;
      answerState = <String, Object?>{
        'question_type': type.id,
        'typed_answer': response,
        'matched_keywords': score.matchedKeywords,
        'is_correct': isCorrect,
      };
    } else {
      return;
    }

    setState(() => _isSubmitting = true);

    await _recordAnswerOutcome(
      current: current,
      isCorrect: isCorrect,
      requireManualAdvance: _shouldRequireManualNextReview(current, isCorrect),
      answerState: answerState,
    );
  }

  void _toggleMultipleResponseOption(int index) {
    if (_isSubmitting || _isCompletingUnlock || _currentQuestionAwaitingNext) {
      return;
    }
    setState(() {
      if (_selectedMultipleOptions.contains(index)) {
        _selectedMultipleOptions.remove(index);
      } else {
        _selectedMultipleOptions.add(index);
      }
    });
    _scheduleSessionPersist();
  }

  Future<void> _submitMultipleResponse() async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length ||
        _selectedMultipleOptions.isEmpty) {
      return;
    }

    final current = _challengeQuestions[_questionIndex];
    final correctIndices = current.correctIndices.toSet();
    final selectedIndices = _selectedMultipleOptions.toSet();
    final isCorrect = _sameIndices(selectedIndices, correctIndices);

    setState(() => _isSubmitting = true);

    await _recordAnswerOutcome(
      current: current,
      isCorrect: isCorrect,
      requireManualAdvance: _shouldRequireManualNextReview(current, isCorrect),
      answerState: <String, Object?>{
        'question_type': QuizType.multipleResponse.id,
        'selected_indices': _normalizedIndices(
          selectedIndices,
          current.options.length,
        ),
        'is_correct': isCorrect,
      },
    );
  }

  void _setMatchingSelection(int leftIndex, int? rightIndex) {
    if (_isSubmitting || _isCompletingUnlock || _currentQuestionAwaitingNext) {
      return;
    }
    setState(() {
      if (rightIndex == null) {
        _matchingSelections.remove(leftIndex);
      } else {
        _matchingSelections.removeWhere(
          (candidateLeftIndex, candidateRightIndex) =>
              candidateLeftIndex != leftIndex &&
              candidateRightIndex == rightIndex,
        );
        _matchingSelections[leftIndex] = rightIndex;
      }
    });
    _scheduleSessionPersist();
  }

  Future<void> _submitMatching() async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length) {
      return;
    }

    final current = _challengeQuestions[_questionIndex];
    final leftItems = current.matchingLeftItems;
    final rightItems = current.matchingRightItems;
    if (leftItems.isEmpty ||
        rightItems.isEmpty ||
        _matchingSelections.length < leftItems.length) {
      return;
    }

    var isCorrect = true;
    for (var i = 0; i < current.matchingPairs.length; i++) {
      final expectedRight = current.matchingPairs[i]['right'] ?? '';
      final selectedRightIndex = _matchingSelections[i];
      if (selectedRightIndex == null ||
          selectedRightIndex < 0 ||
          selectedRightIndex >= rightItems.length ||
          rightItems[selectedRightIndex] != expectedRight) {
        isCorrect = false;
        break;
      }
    }

    setState(() => _isSubmitting = true);

    await _recordAnswerOutcome(
      current: current,
      isCorrect: isCorrect,
      requireManualAdvance: _shouldRequireManualNextReview(current, isCorrect),
      answerState: <String, Object?>{
        'question_type': QuizType.matching.id,
        'matching_selections': {
          for (final entry in _matchingSelections.entries)
            entry.key.toString(): entry.value,
        },
        'is_correct': isCorrect,
      },
    );
  }

  void _toggleFlashcardFace() {
    if (_isSubmitting || _isCompletingUnlock) {
      return;
    }
    setState(() => _flashcardRevealed = !_flashcardRevealed);
    _scheduleSessionPersist();
  }

  void _markFlashcardRecall(bool remembered) {
    if (_isSubmitting || _isCompletingUnlock || !_flashcardRevealed) {
      return;
    }
    setState(() => _flashcardRemembered = remembered);
    _scheduleSessionPersist();
  }

  Future<void> _submitFlashcardNext() async {
    if (_isSubmitting ||
        _isCompletingUnlock ||
        _questionIndex >= _challengeQuestions.length ||
        !_flashcardRevealed ||
        _flashcardRemembered == null) {
      return;
    }

    final current = _challengeQuestions[_questionIndex];
    final remembered = _flashcardRemembered ?? false;
    setState(() => _isSubmitting = true);

    await _recordAnswerOutcome(
      current: current,
      isCorrect: remembered,
      requireManualAdvance: false,
      answerState: <String, Object?>{
        'question_type': QuizType.flashcard.id,
        'flashcard_revealed': true,
        'flashcard_remembered': remembered,
        'is_correct': remembered,
      },
    );
  }

  Widget _buildSingleChoiceOptions(QuestionModel question) {
    final visibleIndices = _visibleOptionIndices(question);
    final answerState = _answerStateForQuestion(question, _questionIndex);
    final selectedFromState = (answerState?['selected_index'] as num?)?.toInt();
    final selectedIndex = selectedFromState ?? _selectedOption;
    final isAnswered = answerState != null;
    final answeredCorrectly = _answerStateIsCorrect(answerState);
    final awaitingNext = _answerStateAwaitingNext(answerState);
    return Column(
      children: [
        ...List.generate(visibleIndices.length, (displayIndex) {
          final optionIndex = visibleIndices[displayIndex];
          final isSelected = selectedIndex == optionIndex;
          final isCorrect = optionIndex == question.correctIndex;
          final showCorrectAnswer =
              isAnswered &&
              ((answeredCorrectly && isSelected && isCorrect) ||
                  (awaitingNext && isCorrect));
          final showWrongSelection =
              isAnswered && awaitingNext && isSelected && !isCorrect;

          Color borderColor = Colors.white24;
          Color bgColor = Colors.white.withValues(alpha: 0.08);

          if (showCorrectAnswer) {
            borderColor = Colors.greenAccent;
            bgColor = Colors.green.withValues(alpha: 0.2);
          } else if (showWrongSelection) {
            borderColor = Colors.redAccent;
            bgColor = Colors.red.withValues(alpha: 0.18);
          }

          IconData? trailingIcon;
          Color? trailingColor;
          if (showCorrectAnswer) {
            trailingIcon = Icons.check_circle_rounded;
            trailingColor = Colors.greenAccent;
          } else if (showWrongSelection) {
            trailingIcon = Icons.cancel_rounded;
            trailingColor = Colors.redAccent;
          }

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Semantics(
              button: true,
              enabled: !_isSubmitting && !_currentQuestionAwaitingNext,
              label:
                  'Answer ${String.fromCharCode(65 + displayIndex)}: ${question.options[optionIndex]}',
              child: InkWell(
                onTap: _isSubmitting || _currentQuestionAwaitingNext
                    ? null
                    : () => _answerSingleChoice(optionIndex),
                borderRadius: BorderRadius.circular(16),
                child: Ink(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: borderColor),
                    color: bgColor,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 13,
                          backgroundColor: Colors.white24,
                          child: Text(
                            String.fromCharCode(65 + displayIndex),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            question.options[optionIndex],
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        if (trailingIcon != null)
                          Icon(trailingIcon, color: trailingColor),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildTrueFalseOptions(QuestionModel question) {
    final visibleIndices = _visibleOptionIndices(question);
    final answerState = _answerStateForQuestion(question, _questionIndex);
    final selectedFromState = (answerState?['selected_index'] as num?)?.toInt();
    final selectedIndex = selectedFromState ?? _selectedOption;
    final isAnswered = answerState != null;
    final answeredCorrectly = _answerStateIsCorrect(answerState);
    final awaitingNext = _answerStateAwaitingNext(answerState);
    return Column(
      children: [
        ...visibleIndices.map((optionIndex) {
          final optionText = _optionText(question, optionIndex);
          final isSelected = selectedIndex == optionIndex;
          final isCorrect = optionIndex == question.correctIndex;
          final showCorrectAnswer =
              isAnswered &&
              ((answeredCorrectly && isSelected && isCorrect) ||
                  (awaitingNext && isCorrect));
          final showWrongSelection =
              isAnswered && awaitingNext && isSelected && !isCorrect;

          Color borderColor = Colors.white24;
          Color background = Colors.white.withValues(alpha: 0.08);
          if (showCorrectAnswer) {
            borderColor = Colors.greenAccent;
            background = Colors.green.withValues(alpha: 0.2);
          } else if (showWrongSelection) {
            borderColor = Colors.redAccent;
            background = Colors.red.withValues(alpha: 0.18);
          } else if (isSelected) {
            borderColor = Colors.white70;
            background = Colors.white.withValues(alpha: 0.16);
          }

          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: _isSubmitting || _currentQuestionAwaitingNext
                    ? null
                    : () => _answerSingleChoice(optionIndex),
                icon: Icon(
                  optionText.toLowerCase() == 'true'
                      ? Icons.check_circle_outline_rounded
                      : Icons.highlight_off_rounded,
                ),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 16,
                  ),
                  side: BorderSide(color: borderColor),
                  backgroundColor: background,
                  foregroundColor: Colors.white,
                  alignment: Alignment.centerLeft,
                ),
                label: Text(optionText),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildMultipleResponseOptions(QuestionModel question) {
    final correctIndices = question.correctIndices.toSet();
    final visibleIndices = _visibleOptionIndices(question);
    final answerState = _answerStateForQuestion(question, _questionIndex);
    final selectedFromState =
        (answerState?['selected_indices'] as List?)
            ?.map((value) => value is num ? value.toInt() : null)
            .whereType<int>()
            .toSet() ??
        _selectedMultipleOptions.toSet();
    final reviewLocked = _answerStateAwaitingNext(answerState);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(
            children: [
              const Icon(Icons.done_all_rounded, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Select all that apply.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ...List.generate(visibleIndices.length, (displayIndex) {
          final optionIndex = visibleIndices[displayIndex];
          final isSelected = selectedFromState.contains(optionIndex);
          final isCorrect = correctIndices.contains(optionIndex);
          final showSubmittedState = answerState != null;

          Color borderColor = Colors.white24;
          Color bgColor = Colors.white.withValues(alpha: 0.08);
          IconData trailingIcon = Icons.add_task_rounded;
          Color trailingColor = Colors.white70;

          if (showSubmittedState && isCorrect) {
            borderColor = Colors.greenAccent;
            bgColor = Colors.green.withValues(alpha: 0.2);
            trailingIcon = Icons.check_circle_rounded;
            trailingColor = Colors.greenAccent;
          } else if (showSubmittedState && isSelected && !isCorrect) {
            borderColor = Colors.redAccent;
            bgColor = Colors.red.withValues(alpha: 0.18);
            trailingIcon = Icons.cancel_rounded;
            trailingColor = Colors.redAccent;
          } else if (isSelected) {
            borderColor = Colors.white;
            bgColor = Colors.white.withValues(alpha: 0.16);
            trailingIcon = Icons.check_circle_outline_rounded;
            trailingColor = Colors.white;
          }

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: InkWell(
              onTap: _isSubmitting || reviewLocked
                  ? null
                  : () => _toggleMultipleResponseOption(optionIndex),
              borderRadius: BorderRadius.circular(16),
              child: Ink(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: borderColor),
                  color: bgColor,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 13,
                        backgroundColor: Colors.white24,
                        child: Text(
                          String.fromCharCode(65 + displayIndex),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          question.options[optionIndex],
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                      Icon(trailingIcon, color: trailingColor),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
        const SizedBox(height: 6),
        if (!reviewLocked)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _isSubmitting || _selectedMultipleOptions.isEmpty
                  ? null
                  : _submitMultipleResponse,
              icon: const Icon(Icons.done_all_rounded),
              label: Text(
                _selectedMultipleOptions.isEmpty
                    ? 'Choose at least one answer'
                    : 'Submit answers',
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTypedAnswerPanel(QuestionModel question) {
    final quizType = _quizTypeFor(question);
    final isEvaluation = quizType == QuizType.evaluation;
    final reference = question.evaluationReferenceAnswer ?? '';
    final reviewLocked = _currentQuestionAwaitingNext;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(
            children: [
              Icon(
                isEvaluation ? Icons.edit_note_rounded : Icons.keyboard_rounded,
                color: Colors.white,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isEvaluation
                      ? 'Write a clear explanation in your own words.'
                      : 'Type the missing word or phrase.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _typedAnswerController,
          enabled: !_isSubmitting && !reviewLocked,
          minLines: isEvaluation ? 5 : 1,
          maxLines: isEvaluation ? 8 : 2,
          textInputAction: TextInputAction.done,
          onChanged: _handleTypedAnswerChanged,
          decoration: InputDecoration(
            hintText: isEvaluation
                ? 'Write your answer here'
                : 'Type your answer',
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.08),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: const BorderSide(color: Colors.white24),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: const BorderSide(color: Colors.white24),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: const BorderSide(color: Colors.white70),
            ),
          ),
          style: const TextStyle(color: Colors.white),
        ),
        if (isEvaluation && reference.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Your answer is checked against the lesson reference.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: Colors.white70),
          ),
        ] else ...[
          const SizedBox(height: 10),
          Text(
            'Use the exact word or a close source-based phrase.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: Colors.white70),
          ),
        ],
        const SizedBox(height: 12),
        if (!reviewLocked)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _isSubmitting || !_typedAnswerHasContent
                  ? null
                  : _submitTypedAnswer,
              icon: Icon(
                isEvaluation ? Icons.rate_review_rounded : Icons.check_rounded,
              ),
              label: Text(isEvaluation ? 'Check response' : 'Check answer'),
            ),
          ),
      ],
    );
  }

  Widget _buildMatchingPanel(QuestionModel question) {
    final leftItems = question.matchingLeftItems;
    final rightItems = question.matchingRightItems;
    final answerState = _answerStateForQuestion(question, _questionIndex);
    final reviewLocked = _answerStateAwaitingNext(answerState);
    final restoredSelections = <int, int>{};
    final rawSelections = answerState?['matching_selections'];
    if (rawSelections is Map) {
      for (final entry in rawSelections.entries) {
        final left = int.tryParse('${entry.key}');
        final right = (entry.value as num?)?.toInt();
        if (left != null && right != null) {
          restoredSelections[left] = right;
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(
            children: [
              const Icon(Icons.hub_rounded, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Match each item with its correct pair.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Each match can be used once.',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: Colors.white70),
        ),
        const SizedBox(height: 10),
        ...List.generate(leftItems.length, (leftIndex) {
          final selectedRight =
              restoredSelections[leftIndex] ?? _matchingSelections[leftIndex];
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    leftItems[leftIndex],
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int>(
                    initialValue: selectedRight,
                    isExpanded: true,
                    dropdownColor: AppTheme.surfaceColor,
                    items: [
                      for (
                        var rightIndex = 0;
                        rightIndex < rightItems.length;
                        rightIndex++
                      )
                        DropdownMenuItem<int>(
                          value: rightIndex,
                          child: Text(rightItems[rightIndex]),
                        ),
                    ],
                    onChanged: _isSubmitting
                        ? null
                        : reviewLocked
                        ? null
                        : (value) => _setMatchingSelection(leftIndex, value),
                    decoration: InputDecoration(
                      labelText: 'Match with',
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.08),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed:
                _isSubmitting ||
                    reviewLocked ||
                    _matchingSelections.length < leftItems.length
                ? null
                : _submitMatching,
            icon: const Icon(Icons.done_all_rounded),
            label: const Text('Submit matches'),
          ),
        ),
      ],
    );
  }

  Widget _buildIncorrectAnswerReviewPanel(QuestionModel question) {
    final answerState = _answerStateForQuestion(question, _questionIndex);
    if (answerState == null ||
        _answerStateIsCorrect(answerState) ||
        !_answerStateAwaitingNext(answerState)) {
      return const SizedBox.shrink();
    }

    final selectedLabel = _reviewSelectedAnswerLabel(question, _questionIndex);
    final correctLabel = _displayCorrectAnswerLabel(question);
    final reachedEnd = _questionIndex + 1 >= _challengeQuestions.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.red.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.redAccent.withValues(alpha: 0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.lightbulb_rounded,
                    color: Colors.amberAccent,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Review the correct answer',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Your answer: $selectedLabel',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: Colors.white70),
              ),
              const SizedBox(height: 6),
              Text(
                'Correct answer: $correctLabel',
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _isSubmitting ? null : _advanceAfterAnswerReview,
            icon: Icon(
              reachedEnd ? Icons.flag_rounded : Icons.arrow_forward_rounded,
            ),
            label: Text(
              reachedEnd
                  ? (_isPracticeMode ? 'View results' : 'Finish round')
                  : 'Next',
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFlashcardPanel(QuestionModel question) {
    final front = _flashcardFrontFor(question);
    final back = _flashcardBackFor(question);
    final showingBack = _flashcardRevealed;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(
            children: [
              Icon(
                showingBack ? Icons.auto_awesome_rounded : Icons.style_rounded,
                color: Colors.white,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  showingBack
                      ? 'Tap again to review the front, then rate your recall.'
                      : 'Tap the card to flip and see the answer.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        InkWell(
          onTap: _isSubmitting ? null : _toggleFlashcardFace,
          borderRadius: BorderRadius.circular(24),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white24),
              color: showingBack
                  ? Colors.white.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 320),
              transitionBuilder: (child, animation) {
                final rotation = Tween<double>(
                  begin: math.pi,
                  end: 0,
                ).animate(animation);
                return AnimatedBuilder(
                  animation: rotation,
                  child: child,
                  builder: (context, animatedChild) {
                    final value = rotation.value;
                    return Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()
                        ..setEntry(3, 2, 0.001)
                        ..rotateY(value),
                      child: animatedChild,
                    );
                  },
                );
              },
              child: Column(
                key: ValueKey<bool>(showingBack),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    showingBack ? 'Back' : 'Front',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: Colors.white70,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    showingBack ? back : front,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (showingBack) ...[
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _isSubmitting
                      ? null
                      : () => _markFlashcardRecall(false),
                  style: FilledButton.styleFrom(
                    backgroundColor: _flashcardRemembered == false
                        ? Colors.white.withValues(alpha: 0.18)
                        : Colors.white.withValues(alpha: 0.1),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Need review'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _isSubmitting
                      ? null
                      : () => _markFlashcardRecall(true),
                  style: FilledButton.styleFrom(
                    backgroundColor: _flashcardRemembered == true
                        ? Colors.green.withValues(alpha: 0.34)
                        : null,
                  ),
                  icon: const Icon(Icons.check_circle_rounded),
                  label: const Text('I remembered'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed:
                !showingBack || _flashcardRemembered == null || _isSubmitting
                ? null
                : _submitFlashcardNext,
            icon: const Icon(Icons.arrow_forward_rounded),
            label: const Text('Next'),
          ),
        ),
      ],
    );
  }

  Widget _buildQuestionInteraction(QuestionModel question) {
    switch (_quizTypeFor(question)) {
      case QuizType.multipleChoice:
      case QuizType.identification:
        return _buildSingleChoiceOptions(question);
      case QuizType.trueFalse:
        return _buildTrueFalseOptions(question);
      case QuizType.multipleResponse:
        return _buildMultipleResponseOptions(question);
      case QuizType.fillInTheBlanks:
      case QuizType.evaluation:
        return _buildTypedAnswerPanel(question);
      case QuizType.matching:
        return _buildMatchingPanel(question);
      case QuizType.flashcard:
        return _buildFlashcardPanel(question);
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
            'Emergency unlock available again in ${hours}h ${minutes}m.',
          ),
        ),
      );
      setState(() => _emergencyCooldown = cooldown);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: const Text('Emergency unlock'),
          content: const Text(
            'Use this only when needed. It unlocks for 5 minutes and works once every 24 hours.',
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
          content: Text('Emergency unlock granted for 5 minutes.'),
        ),
      );
      await _recordQuizSessionIfNeeded();
      await _clearSessionState();
      final resumedTargetApp = await _launchUnlockedTargetAppIfNeeded();
      if (!resumedTargetApp && _shouldAttemptTargetLaunch && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Unlocked, but ${widget.packageName} could not be opened automatically.',
            ),
          ),
        );
      }
      Navigator.of(context).pop(true);
      return;
    }

    await _loadEmergencyCooldown();
  }

  Widget _buildSessionMoodBanner(QuestionModel question) {
    final total = _challengeQuestions.length;
    final currentNumber = _questionIndex + 1;
    final quizType = _quizTypeFor(question);

    String title;
    String subtitle;
    IconData icon;

    if (currentNumber == total) {
      title = 'Final stretch';
      subtitle = _isPracticeMode
          ? 'Finish strong and check your score.'
          : 'One more careful answer before the unlock check ends.';
      icon = Icons.flag_rounded;
    } else if (_correctCount == _questionIndex && _questionIndex > 0) {
      title = 'Great rhythm';
      subtitle =
          'You are on pace. Keep the same focus for this ${quizType.label.toLowerCase()} question.';
      icon = Icons.local_fire_department_rounded;
    } else if (_questionIndex == 0) {
      title = 'Warm-up round';
      subtitle = 'Start with one clean answer and build momentum.';
      icon = Icons.bolt_rounded;
    } else {
      title = 'Stay steady';
      subtitle = 'Use the source clues and keep moving one answer at a time.';
      icon = Icons.psychology_alt_rounded;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Icon(icon, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Colors.white70,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final emergencyStatus = _emergencyCooldown == null
        ? 'Emergency unlock is available (once per 24h).'
        : 'Emergency unlock cooldown active.';

    if (!_configReady) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final lockedQuestionsExhausted =
        _hasStrictAssignedQuiz &&
        !_isPracticeMode &&
        (_lockedQuizSelection?.allConfiguredQuestionsExhausted ?? false);

    if (_questions.isEmpty || _challengeQuestions.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(_screenTitle)),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_isPracticeMode)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Chip(label: Text('Set: $_sourceScopeLabel')),
                        Chip(label: Text('Order: $_orderModeLabel')),
                        Chip(
                          label: Text(
                            'Difficulty: ${_selectedDifficulty.toUpperCase()}',
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                _QuizConfigCard(
                  selectedDifficulty: _selectedDifficulty,
                  selectedSourceFile: _selectedSourceFile,
                  selectedQuizTypes: _selectedQuizTypes,
                  availableFiles: _effectiveAvailableFiles,
                  selectedUnlockMinutes: _unlockIntervalMinutes,
                  spacedRepetitionMode: _spacedRepetitionMode,
                  weakTopicFocus: _weakTopicFocus,
                  weakTopics: _weakTopics,
                  adaptiveDifficultyHint: _adaptiveDifficultyHint,
                  unlockMinutesController: _unlockMinutesController,
                  sourceSelectionEnabled:
                      !_hasStrictAssignedQuiz &&
                      _requestedSourceFiles.length != 1,
                  quizTypeSelectionEnabled: !_hasStrictAssignedQuiz,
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
              const SizedBox(height: 16),
              if (lockedQuestionsExhausted)
                _LockedQuizExhaustedCard(
                  packageName: widget.packageName,
                  summary: _lockedQuizProgress.overallScore,
                  onContinue: _completeSuccessfulUnlock,
                )
              else ...[
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: SizedBox.shrink(),
                ),
                Center(
                  child: Text(_emptyStateMessage, textAlign: TextAlign.center),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final q = _challengeQuestions[_questionIndex];
    final progress = ((_questionIndex + 1) / _challengeQuestions.length).clamp(
      0.0,
      1.0,
    );

    return PopScope(
      canPop: _isPracticeMode,
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(gradient: AppTheme.primaryGradient),
          child: SafeArea(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              padding: const EdgeInsets.all(16),
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final compactHeader = constraints.maxWidth < 430;
                    final leadingButton = _isPracticeMode
                        ? IconButton(
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: const Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                            ),
                            tooltip: 'Back',
                          )
                        : IconButton(
                            onPressed: _strictQuestionOnlyMode
                                ? null
                                : _requestEmergencyUnlock,
                            icon: const Icon(
                              Icons.warning_amber_rounded,
                              color: Colors.white,
                            ),
                            tooltip: _strictQuestionOnlyMode
                                ? 'Emergency unlock disabled during strict lock'
                                : 'Emergency unlock',
                          );
                    final hasLinkedSourceText = _linkedReviewSourceFiles(
                      q,
                    ).isNotEmpty;
                    final reviewButton = compactHeader
                        ? IconButton.filledTonal(
                            onPressed: hasLinkedSourceText
                                ? () => _openExtractedTextReview(q)
                                : null,
                            icon: const Icon(Icons.menu_book_rounded),
                            tooltip: hasLinkedSourceText
                                ? 'Review extracted text'
                                : 'Extracted text unavailable',
                          )
                        : FilledButton.tonalIcon(
                            onPressed: hasLinkedSourceText
                                ? () => _openExtractedTextReview(q)
                                : null,
                            icon: const Icon(Icons.menu_book_rounded),
                            label: const Text('Review Text'),
                          );

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            leadingButton,
                            Expanded(
                              child: Text(
                                _screenTitle,
                                textAlign: compactHeader
                                    ? TextAlign.left
                                    : TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (!compactHeader) reviewButton,
                          ],
                        ),
                        if (compactHeader) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: reviewButton,
                          ),
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: progress),
                    duration: const Duration(milliseconds: 360),
                    curve: Curves.easeOutCubic,
                    builder: (context, animatedProgress, _) {
                      return LinearProgressIndicator(
                        value: animatedProgress,
                        minHeight: 8,
                        backgroundColor: Colors.white24,
                        valueColor: const AlwaysStoppedAnimation(Colors.white),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                _QuestionStepRail(
                  total: _challengeQuestions.length,
                  currentIndex: _questionIndex,
                  answeredCount: _answerStatesByQuestionKey.length,
                ),
                const SizedBox(height: 6),
                Text(
                  'Question ${_questionIndex + 1}/${_challengeQuestions.length} - Correct: $_correctCount',
                  style: const TextStyle(color: Colors.white70),
                  textAlign: TextAlign.right,
                ),
                const SizedBox(height: 10),
                _buildSessionMoodBanner(q),
                const SizedBox(height: 16),
                if (_strictQuestionOnlyMode)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Chip(
                            label: Text(
                              _isPracticeMode
                                  ? 'Order: $_orderModeLabel'
                                  : 'Difficulty: ${_selectedDifficulty.toUpperCase()}',
                            ),
                          ),
                          Chip(label: Text('Source: $_sourceScopeLabel')),
                          if (!_isPracticeMode)
                            Chip(
                              label: Text('Unlock: ${_unlockIntervalMinutes}m'),
                            ),
                        ],
                      ),
                    ),
                  )
                else
                  _QuizConfigCard(
                    selectedDifficulty: _selectedDifficulty,
                    selectedSourceFile: _selectedSourceFile,
                    selectedQuizTypes: _selectedQuizTypes,
                    availableFiles: _effectiveAvailableFiles,
                    selectedUnlockMinutes: _unlockIntervalMinutes,
                    spacedRepetitionMode: _spacedRepetitionMode,
                    weakTopicFocus: _weakTopicFocus,
                    weakTopics: _weakTopics,
                    adaptiveDifficultyHint: _adaptiveDifficultyHint,
                    unlockMinutesController: _unlockMinutesController,
                    sourceSelectionEnabled:
                        !_hasStrictAssignedQuiz &&
                        _requestedSourceFiles.length != 1,
                    quizTypeSelectionEnabled: !_hasStrictAssignedQuiz,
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
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 320),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: FadeTransition(
                    key: ValueKey<int>(_questionIndex),
                    opacity: _fadeIn,
                    child: _QuestionCard(
                      questionText: q.question,
                      difficulty: q.difficulty,
                      sourceFile: q.sourceFile,
                      quizType: inferQuizType(q),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                _buildQuestionInteraction(q),
                _buildIncorrectAnswerReviewPanel(q),
                if (_isSubmitting)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Center(
                      child: SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  _currentQuestionAwaitingNext
                      ? 'Review the correct answer, then tap Next to continue.'
                      : _isPracticeMode
                      ? 'Finish all questions to view your score summary.'
                      : (_strictQuestionOnlyMode
                            ? 'Strict lock active: answer the current question to continue.'
                            : emergencyStatus),
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool get _shouldAttemptTargetLaunch {
    final normalized = widget.packageName.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }
    return !normalized.startsWith('manual.');
  }

  Future<bool> _launchUnlockedTargetAppIfNeeded() async {
    if (!_shouldAttemptTargetLaunch) {
      return false;
    }
    var launched = false;
    try {
      launched = await NativeChannelService.launchAppByPackage(
        widget.packageName,
      );
    } catch (_) {
      launched = false;
    }

    try {
      final movedToBack = await NativeChannelService.moveTaskToBack();
      return launched || movedToBack;
    } catch (_) {
      return launched;
    }
  }

  Future<void> _recordQuizSessionIfNeeded() async {
    if (_quizSessionRecorded) {
      return;
    }
    _quizSessionRecorded = true;
    try {
      await _db.recordQuizSessionDuration(
        startedAt: _sessionStartedAt,
        endedAt: DateTime.now(),
      );
    } catch (_) {
      // Keep unlock flow stable if stats persistence is temporarily unavailable.
    }
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.questionText,
    required this.difficulty,
    required this.sourceFile,
    required this.quizType,
  });

  final String questionText;
  final String difficulty;
  final String? sourceFile;
  final QuizType quizType;

  @override
  Widget build(BuildContext context) {
    final sourceLabel = sourceFile ?? 'Manual note';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _QuizTypeAnimatedHeader(quizType: quizType),
            const SizedBox(height: 10),
            Text('Study Check', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Text(questionText, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  'Difficulty: ${difficulty.toUpperCase()}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Text(
                  'Source: $sourceLabel',
                  style: Theme.of(context).textTheme.bodySmall,
                  softWrap: true,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ExtractedTextReviewSheet extends StatefulWidget {
  const _ExtractedTextReviewSheet({
    required this.sourceFiles,
    required this.questionText,
    required this.correctAnswerText,
    this.initialSourceFileName,
  });

  final List<StudyFileModel> sourceFiles;
  final String? initialSourceFileName;
  final String questionText;
  final String correctAnswerText;

  @override
  State<_ExtractedTextReviewSheet> createState() =>
      _ExtractedTextReviewSheetState();
}

class _ExtractedTextReviewSheetState extends State<_ExtractedTextReviewSheet> {
  late String _selectedSourceFileName;

  @override
  void initState() {
    super.initState();
    final initial = StudyFileIntegrityService.sanitizeSelectedFileName(
      widget.initialSourceFileName,
      availableFiles: widget.sourceFiles,
    );
    _selectedSourceFileName = initial ?? widget.sourceFiles.first.fileName;
  }

  @override
  Widget build(BuildContext context) {
    final selectedFile = widget.sourceFiles.firstWhere(
      (file) =>
          StudyFileIntegrityService.normalizedFileName(file.fileName) ==
          StudyFileIntegrityService.normalizedFileName(_selectedSourceFileName),
      orElse: () => widget.sourceFiles.first,
    );
    final focusTokens = QuizSourceReviewService.buildFocusTokens(
      questionText: widget.questionText,
      correctAnswer: widget.correctAnswerText,
    );
    final highlightedBlocks = QuizSourceReviewService.extractRelevantBlocks(
      text: selectedFile.extractedText,
      focusTokens: focusTokens,
    );
    final allBlocks = QuizSourceReviewService.splitIntoReadableBlocks(
      selectedFile.extractedText,
    );

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Review Extracted Text',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Check the linked source text without leaving your quiz.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Close',
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                if (widget.sourceFiles.length > 1) ...[
                  Text(
                    'Linked source files',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: widget.sourceFiles
                        .map((file) {
                          final selected =
                              StudyFileIntegrityService.normalizedFileName(
                                file.fileName,
                              ) ==
                              StudyFileIntegrityService.normalizedFileName(
                                _selectedSourceFileName,
                              );
                          return ChoiceChip(
                            selected: selected,
                            onSelected: (_) {
                              setState(
                                () => _selectedSourceFileName = file.fileName,
                              );
                            },
                            label: Text(file.fileName),
                          );
                        })
                        .toList(growable: false),
                  ),
                  const SizedBox(height: 16),
                ],
                _InfoHighlightCard(
                  icon: Icons.description_rounded,
                  title: 'Current source',
                  body: selectedFile.fileName,
                ),
                const SizedBox(height: 12),
                _InfoHighlightCard(
                  icon: Icons.lightbulb_rounded,
                  title: 'Most relevant to this question',
                  body: widget.correctAnswerText,
                  subtitle: widget.questionText,
                ),
                if (highlightedBlocks.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Helpful source sections',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ...highlightedBlocks.map(
                    (block) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _SourceTextBlockCard(
                        block: block,
                        focusTokens: focusTokens,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Text(
                  'Full extracted text',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                if (allBlocks.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No extracted text is available for this source file yet.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  )
                else
                  ...allBlocks.map(
                    (block) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _SourceTextBlockCard(
                        block: block,
                        focusTokens: focusTokens,
                        emphasizeHeading:
                            QuizSourceReviewService.isHeadingLikeBlock(block),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoHighlightCard extends StatelessWidget {
  const _InfoHighlightCard({
    required this.icon,
    required this.title,
    required this.body,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: Icon(icon, color: Theme.of(context).colorScheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    subtitle!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceTextBlockCard extends StatelessWidget {
  const _SourceTextBlockCard({
    required this.block,
    required this.focusTokens,
    this.emphasizeHeading = false,
  });

  final String block;
  final Set<String> focusTokens;
  final bool emphasizeHeading;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final baseStyle = Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(height: 1.45);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: SelectableText.rich(
          _buildHighlightedSpan(
            block,
            baseStyle: emphasizeHeading
                ? Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                  )
                : baseStyle,
            highlightStyle: (baseStyle ?? const TextStyle()).copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.w700,
              backgroundColor: colorScheme.primary.withValues(alpha: 0.12),
            ),
          ),
        ),
      ),
    );
  }

  TextSpan _buildHighlightedSpan(
    String text, {
    TextStyle? baseStyle,
    required TextStyle highlightStyle,
  }) {
    final parts = RegExp(r'[A-Za-z0-9]+|[^A-Za-z0-9]+')
        .allMatches(text)
        .map((match) => match.group(0) ?? '')
        .toList(growable: false);
    return TextSpan(
      children: [
        for (final part in parts)
          TextSpan(
            text: part,
            style: _shouldHighlight(part) ? highlightStyle : baseStyle,
          ),
      ],
    );
  }

  bool _shouldHighlight(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized.length >= 3 && focusTokens.contains(normalized);
  }
}

class _QuizTypeAnimatedHeader extends StatelessWidget {
  const _QuizTypeAnimatedHeader({required this.quizType});

  final QuizType quizType;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final labelStyle = Theme.of(
      context,
    ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700);

    return TweenAnimationBuilder<double>(
      key: ValueKey<String>(quizType.id),
      tween: Tween<double>(begin: 0.92, end: 1),
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutBack,
      builder: (context, value, child) {
        return Transform.scale(
          scale: value,
          child: Opacity(opacity: value.clamp(0.0, 1.0), child: child),
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _QuizTypeGlyph(quizType: quizType),
            const SizedBox(width: 8),
            Text(quizType.label, style: labelStyle),
          ],
        ),
      ),
    );
  }
}

class _QuizTypeGlyph extends StatelessWidget {
  const _QuizTypeGlyph({required this.quizType});

  final QuizType quizType;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    switch (quizType) {
      case QuizType.identification:
        return Icon(Icons.search_rounded, color: cs.primary, size: 20);
      case QuizType.trueFalse:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.green.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            'TF',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Colors.green.shade800,
              fontWeight: FontWeight.w800,
            ),
          ),
        );
      case QuizType.flashcard:
        return Icon(Icons.style_rounded, color: cs.primary, size: 20);
      case QuizType.multipleChoice:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            return Container(
              width: 6,
              height: 6,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: i == 0 ? cs.primary : cs.primary.withValues(alpha: 0.32),
                shape: BoxShape.circle,
              ),
            );
          }),
        );
      case QuizType.fillInTheBlanks:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (_) {
            return Container(
              width: 12,
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(2),
              ),
            );
          }),
        );
      case QuizType.matching:
        return SizedBox(
          width: 28,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(width: 16, height: 2, color: cs.primary),
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: cs.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: cs.secondary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        );
      case QuizType.multipleResponse:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.check_rounded, size: 16),
            SizedBox(width: 2),
            Icon(Icons.check_rounded, size: 16),
          ],
        );
      case QuizType.evaluation:
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(width: 4, height: 7, color: cs.primary),
            const SizedBox(width: 3),
            Container(width: 4, height: 11, color: cs.secondary),
            const SizedBox(width: 3),
            Container(width: 4, height: 9, color: cs.tertiary),
          ],
        );
    }
  }
}

class _QuestionStepRail extends StatelessWidget {
  const _QuestionStepRail({
    required this.total,
    required this.currentIndex,
    required this.answeredCount,
  });

  final int total;
  final int currentIndex;
  final int answeredCount;

  @override
  Widget build(BuildContext context) {
    final visible = total > 18 ? 18 : total;
    if (visible <= 0) {
      return const SizedBox.shrink();
    }

    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: List.generate(visible, (i) {
              final logicalIndex = ((i / visible) * total).floor();
              final isCurrent = logicalIndex == currentIndex;
              final isDone = logicalIndex < answeredCount;

              return AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                width: isCurrent ? 20 : 12,
                height: 8,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: isCurrent
                      ? Colors.amberAccent
                      : (isDone ? Colors.white : Colors.white30),
                ),
              );
            }),
          ),
        ),
      ],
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
    this.sourceSelectionEnabled = true,
    this.quizTypeSelectionEnabled = true,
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
  final bool sourceSelectionEnabled;
  final bool quizTypeSelectionEnabled;
  final Future<void> Function(String value) onDifficultyChanged;
  final Future<void> Function(String? value) onSourceFileChanged;
  final Future<void> Function(QuizType type) onQuizTypeToggle;
  final Future<void> Function(bool value) onSpacedRepetitionChanged;
  final Future<void> Function(bool value) onWeakTopicFocusChanged;
  final Future<void> Function(int value) onUnlockMinutesPresetTap;
  final Future<void> Function(String value) onUnlockMinutesSubmitted;

  @override
  Widget build(BuildContext context) {
    final sourceItems = StudyFileIntegrityService.deduplicateFiles(
      availableFiles,
    );
    final safeSelectedSourceFile =
        StudyFileIntegrityService.sanitizeSelectedFileName(
          selectedSourceFile,
          availableFiles: sourceItems,
        );
    final sourceDropdownKey = ValueKey<String>(
      'source-file-${safeSelectedSourceFile ?? 'all'}-${sourceItems.map((file) => StudyFileIntegrityService.normalizedFileName(file.fileName)).join('|')}',
    );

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
            Text(
              'Quiz types (single or mixed)',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: studyQuizTypes().map((type) {
                return FilterChip(
                  label: Text(type.label),
                  selected: selectedQuizTypes.contains(type),
                  onSelected: quizTypeSelectionEnabled
                      ? (_) {
                          onQuizTypeToggle(type);
                        }
                      : null,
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
              key: sourceDropdownKey,
              initialValue: safeSelectedSourceFile,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Source file',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('All sources'),
                ),
                ...sourceItems.map(
                  (f) => DropdownMenuItem<String?>(
                    value: f.fileName,
                    child: Text(
                      '${f.fileName} (${f.fileType})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: sourceSelectionEnabled
                  ? (value) {
                      onSourceFileChanged(value);
                    }
                  : null,
            ),
            const SizedBox(height: 10),
            Text(
              'Re-lock interval (minutes)',
              style: Theme.of(context).textTheme.labelLarge,
            ),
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

class _PracticeQuizResultSheet extends StatelessWidget {
  const _PracticeQuizResultSheet({
    required this.quizSetTitle,
    required this.orderLabel,
    required this.totalQuestions,
    required this.correctAnswers,
    required this.wrongAnswers,
    required this.scorePercent,
  });

  final String quizSetTitle;
  final String orderLabel;
  final int totalQuestions;
  final int correctAnswers;
  final int wrongAnswers;
  final int scorePercent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final encouragement = scorePercent >= 90
        ? 'Excellent recall. You are ready for a harder round.'
        : (scorePercent >= 70
              ? 'Solid work. Review the misses and run it again.'
              : 'Good effort. A quick review round will help this stick.');
    final accent = scorePercent >= 90
        ? Colors.green
        : (scorePercent >= 70 ? Colors.orange : theme.colorScheme.primary);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.center,
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  scorePercent >= 90
                      ? Icons.emoji_events_rounded
                      : Icons.insights_rounded,
                  size: 30,
                  color: accent,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Quiz complete',
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              quizSetTitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              encouragement,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer.withValues(
                  alpha: 0.72,
                ),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Column(
                children: [
                  Text(
                    '$scorePercent%',
                    style: theme.textTheme.displaySmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('Final score', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Chip(label: Text('Order: $orderLabel')),
                      Chip(label: Text('Total questions: $totalQuestions')),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: (scorePercent / 100).clamp(0.0, 1.0),
                      minHeight: 8,
                      backgroundColor: theme.colorScheme.surfaceContainerHigh,
                      valueColor: AlwaysStoppedAnimation<Color>(accent),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _ResultMetricCard(
                    label: 'Correct answers',
                    value: correctAnswers.toString(),
                    icon: Icons.check_circle_rounded,
                    color: Colors.green,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _ResultMetricCard(
                    label: 'Wrong answers',
                    value: wrongAnswers.toString(),
                    icon: Icons.cancel_rounded,
                    color: Colors.redAccent,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(true),
              icon: const Icon(Icons.replay_rounded),
              label: const Text('Try Again'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(
                  AppLayoutTokens.buttonHeight,
                ),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).pop(false),
              icon: const Icon(Icons.done_rounded),
              label: const Text('Done'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(
                  AppLayoutTokens.buttonHeight,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LockedQuizResultSheet extends StatelessWidget {
  const _LockedQuizResultSheet({
    required this.packageName,
    required this.totalQuestions,
    required this.requiredCorrectAnswers,
    required this.roundSummary,
    required this.overallSummary,
    required this.passed,
  });

  final String packageName;
  final int totalQuestions;
  final int requiredCorrectAnswers;
  final LockedAppQuizScoreSummary roundSummary;
  final LockedAppQuizScoreSummary overallSummary;
  final bool passed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = passed ? Colors.green : theme.colorScheme.primary;
    final title = passed ? 'Unlock ready' : 'Round complete';
    final message = passed
        ? 'You reached the unlock target. Open the app when you are ready.'
        : 'Check your score, then continue with the remaining questions.';
    final roundScorePercent = roundSummary.attempted <= 0
        ? 0
        : roundSummary.accuracyPercent.round();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.center,
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  passed ? Icons.lock_open_rounded : Icons.flag_rounded,
                  size: 30,
                  color: accent,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer.withValues(
                  alpha: 0.72,
                ),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Column(
                children: [
                  Text(
                    '$roundScorePercent%',
                    style: theme.textTheme.displaySmall?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('Round score', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Chip(label: Text('This round: $totalQuestions items')),
                      Chip(
                        label: Text(
                          'Unlock target: $requiredCorrectAnswers correct',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: (roundScorePercent / 100).clamp(0.0, 1.0),
                      minHeight: 8,
                      backgroundColor: theme.colorScheme.surfaceContainerHigh,
                      valueColor: AlwaysStoppedAnimation<Color>(accent),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _ResultMetricCard(
                    label: 'Correct answers',
                    value: roundSummary.correct.toString(),
                    icon: Icons.check_circle_rounded,
                    color: Colors.green,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _ResultMetricCard(
                    label: 'Wrong answers',
                    value: roundSummary.wrong.toString(),
                    icon: Icons.cancel_rounded,
                    color: Colors.redAccent,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _LockedQuizScoreBreakdownCard(
              title: 'Score by quiz type',
              summary: roundSummary,
            ),
            const SizedBox(height: 12),
            _LockedQuizScoreBreakdownCard(
              title: 'Overall progress',
              summary: overallSummary,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(true),
              icon: Icon(
                passed
                    ? Icons.open_in_new_rounded
                    : Icons.arrow_forward_rounded,
              ),
              label: Text(passed ? 'Open App' : 'Next Round'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(
                  AppLayoutTokens.buttonHeight,
                ),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).pop(false),
              icon: const Icon(Icons.done_rounded),
              label: const Text('Close'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(
                  AppLayoutTokens.buttonHeight,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LockedQuizExhaustedCard extends StatelessWidget {
  const _LockedQuizExhaustedCard({
    required this.packageName,
    required this.summary,
    required this.onContinue,
  });

  final String packageName;
  final LockedAppQuizScoreSummary summary;
  final Future<void> Function() onContinue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accuracyPercent = summary.attempted <= 0
        ? 0
        : summary.accuracyPercent.round();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.emoji_events_rounded,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'All selected questions completed',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'This locked app has no remaining unanswered items in the selected quiz set.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(label: Text('Total score: $accuracyPercent%')),
                Chip(label: Text('Correct: ${summary.correct}')),
                Chip(label: Text('Wrong: ${summary.wrong}')),
              ],
            ),
            const SizedBox(height: 14),
            _LockedQuizScoreBreakdownCard(
              title: 'Score by quiz type',
              summary: summary,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onContinue,
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('Open App'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(
                  AppLayoutTokens.buttonHeight,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LockedQuizScoreBreakdownCard extends StatelessWidget {
  const _LockedQuizScoreBreakdownCard({
    required this.title,
    required this.summary,
  });

  final String title;
  final LockedAppQuizScoreSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scoredTypes = studyQuizTypes()
        .where((type) => summary.scoreForType(type).attempted > 0)
        .toList(growable: false);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          if (scoredTypes.isEmpty)
            Text(
              'No quiz answers recorded yet.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          else
            ...scoredTypes.map(
              (type) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _LockedQuizTypeScoreRow(
                  label: type.label,
                  summary: summary.scoreForType(type),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LockedQuizTypeScoreRow extends StatelessWidget {
  const _LockedQuizTypeScoreRow({required this.label, required this.summary});

  final String label;
  final LockedAppQuizTypeScoreSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Text(
          '${summary.correct}/${summary.attempted}',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 64,
          child: Text(
            '${summary.accuracyPercent.round()}%',
            textAlign: TextAlign.right,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _ResultMetricCard extends StatelessWidget {
  const _ResultMetricCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(height: 10),
          Text(
            value,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
