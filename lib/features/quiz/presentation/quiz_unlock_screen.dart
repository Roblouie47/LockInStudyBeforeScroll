import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/models/quiz_type.dart';
import '../../../../core/services/quiz_personalization_service.dart';
import '../../../../core/services/lock_flow_service.dart';
import '../../../../core/services/native_channel_service.dart';
import '../../../../core/services/onboarding_service.dart';
import '../../../../core/services/scoped_quiz_selection_service.dart';
import '../../../../core/services/study_file_integrity_service.dart';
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
    this.initialSourceFiles,
    this.initialQuizTypeIds,
    this.initialUnlockIntervalMinutes,
    this.enforceAssignedQuiz = false,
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

  @override
  State<QuizUnlockScreen> createState() => _QuizUnlockScreenState();
}

class _QuizUnlockScreenState extends State<QuizUnlockScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _db = DatabaseHelper.instance;
  final _sync = SyncQueueService.instance;
  final _unlockMinutesController = TextEditingController();
  final _typedAnswerController = TextEditingController();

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
  final bool _strictQuestionOnlyMode = true;
  bool _attemptedSessionRestore = false;
  bool _quizSessionRecorded = false;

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
    _loadEmergencyCooldown();
    _loadUnlockInterval();
    _refreshAdaptiveSignals();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _animationController.dispose();
    _unlockMinutesController.dispose();
    _typedAnswerController.dispose();
    unawaited(_recordQuizSessionIfNeeded());
    super.dispose();
  }

  String get _sessionStorageKey => _sessionStorageScopedKey;

  List<String> get _requestedSourceFiles {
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

  bool get _hasScopedSourceSet => _requestedSourceFiles.isNotEmpty;

  bool get _hasStrictAssignedQuiz => widget.enforceAssignedQuiz;

  String get _sessionScopeKey {
    final typeIds =
        (widget.initialQuizTypeIds ?? const <String>[])
            .map((value) => value.trim().toLowerCase())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList(growable: false)
          ..sort();

    final parts = <String>[
      widget.packageName.trim().toLowerCase(),
      widget.initialDifficulty?.trim().toLowerCase() ?? '',
      widget.initialUnlockIntervalMinutes?.toString() ?? '',
      widget.enforceAssignedQuiz ? 'locked' : 'open',
      _requestedSourceFiles.join(','),
      typeIds.join(','),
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
    final cooldown = await LockFlowService.emergencyUnlockCooldownRemaining();
    if (!mounted) {
      return;
    }
    setState(() => _emergencyCooldown = cooldown);
  }

  Future<void> _loadConfigAndQuestions() async {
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
        (widget.initialQuizTypeIds ?? const <String>[])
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

    if (_hasScopedSourceSet) {
      final effectiveSourceFiles =
          _selectedSourceFile != null &&
              _requestedSourceFiles.contains(_selectedSourceFile)
          ? <String>[_selectedSourceFile!]
          : _requestedSourceFiles;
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

    final picked = List<QuestionModel>.from(questions)..shuffle();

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
      _isSubmitting = false;
      _answerStatesByQuestionKey
        ..clear()
        ..addAll(nextAnswerStates);
    });
    _typedAnswerController.text = nextTypedAnswer;

    await _persistSessionState();

    _animationController.forward(from: 0);
  }

  void _startNewRound() {
    final next = List<QuestionModel>.from(_questions)..shuffle();
    setState(() {
      _challengeQuestions = next;
      _correctCount = 0;
      _questionIndex = 0;
      _selectedOption = null;
      _selectedMultipleOptions.clear();
      _matchingSelections.clear();
      _flashcardRevealed = false;
      _flashcardRemembered = null;
      _isSubmitting = false;
      _isCompletingUnlock = false;
      _answerStatesByQuestionKey.clear();
    });
    _typedAnswerController.clear();
    _persistSessionState();
    _animationController.forward(from: 0);
  }

  int _questionKey(QuestionModel question, int index) {
    return question.id ?? (question.noteId * 100000 + index);
  }

  StudyFileModel? _resolveSourceFile(String? sourceFileName) {
    if (sourceFileName == null || sourceFileName.trim().isEmpty) {
      return null;
    }
    final selectedKey = StudyFileIntegrityService.normalizedFileName(
      sourceFileName,
    );
    for (final file in _availableFiles) {
      if (StudyFileIntegrityService.normalizedFileName(file.fileName) ==
          selectedKey) {
        return file;
      }
    }
    return null;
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
    if (_hasStrictAssignedQuiz) {
      return 'No questions are available in the assigned quiz yet.';
    }
    if (_hasScopedSourceSet) {
      return 'No questions matched this quiz set. The app stayed inside the selected source set.';
    }
    return 'No questions found for the selected source, difficulty, and quiz type.';
  }

  Set<String> _tokenize(String text) {
    return text
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((e) => e.trim())
        .where((e) => e.length >= 3)
        .toSet();
  }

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

  String _normalizeTypedValue(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String _stripLeadingArticle(String input) {
    return input.replaceFirst(RegExp(r'^(a|an|the)\s+'), '').trim();
  }

  bool _matchesTypedAnswer(String input, List<String> acceptableAnswers) {
    final normalizedInput = _normalizeTypedValue(input);
    if (normalizedInput.isEmpty) {
      return false;
    }
    final inputVariants = <String>{
      normalizedInput,
      _stripLeadingArticle(normalizedInput),
    }..removeWhere((value) => value.isEmpty);
    for (final answer in acceptableAnswers) {
      final normalizedAnswer = _normalizeTypedValue(answer);
      if (normalizedAnswer.isEmpty) {
        continue;
      }
      final answerVariants = <String>{
        normalizedAnswer,
        _stripLeadingArticle(normalizedAnswer),
      }..removeWhere((value) => value.isEmpty);
      if (inputVariants.any(answerVariants.contains)) {
        return true;
      }
    }
    return false;
  }

  List<String> _keywordListFromText(String input) {
    const stopWords = <String>{
      'about',
      'after',
      'again',
      'also',
      'and',
      'are',
      'because',
      'being',
      'between',
      'could',
      'does',
      'from',
      'have',
      'into',
      'just',
      'more',
      'that',
      'their',
      'there',
      'these',
      'they',
      'this',
      'through',
      'under',
      'what',
      'when',
      'which',
      'with',
      'your',
    };
    return _normalizeTypedValue(input)
        .split(' ')
        .where((token) => token.length >= 4 && !stopWords.contains(token))
        .toSet()
        .toList(growable: false);
  }

  ({bool isCorrect, List<String> matchedKeywords}) _scoreEvaluationAnswer(
    QuestionModel question,
    String response,
  ) {
    final normalizedResponse = _normalizeTypedValue(response);
    if (normalizedResponse.isEmpty) {
      return (isCorrect: false, matchedKeywords: const <String>[]);
    }

    final keywords = question.evaluationKeywords.isNotEmpty
        ? question.evaluationKeywords
        : _keywordListFromText(question.evaluationReferenceAnswer ?? '');
    final responseTokens = normalizedResponse
        .split(' ')
        .where((token) => token.isNotEmpty)
        .toSet();
    final matchedKeywords = keywords
        .map((keyword) => _normalizeTypedValue(keyword))
        .where(
          (keyword) => keyword.isNotEmpty && responseTokens.contains(keyword),
        )
        .toSet()
        .toList(growable: false);
    final reference = _normalizeTypedValue(
      question.evaluationReferenceAnswer ?? '',
    );
    final referencesEnoughDetail = normalizedResponse.length >= 18;
    final referenceMatch =
        reference.isNotEmpty &&
        referencesEnoughDetail &&
        (normalizedResponse.contains(reference) ||
            reference.contains(normalizedResponse));
    final requiredKeywordMatches = keywords.length >= 5
        ? 3
        : keywords.length >= 3
        ? 2
        : keywords.isEmpty
        ? 0
        : 1;
    final isCorrect =
        referenceMatch ||
        (referencesEnoughDetail &&
            (requiredKeywordMatches == 0 ||
                matchedKeywords.length >= requiredKeywordMatches));
    return (isCorrect: isCorrect, matchedKeywords: matchedKeywords);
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

  String _buildSourceExplanation(QuestionModel question) {
    final source = _resolveSourceFile(question.sourceFile);
    final raw = source?.extractedText.trim() ?? '';
    if (raw.isEmpty) {
      return 'No source text is available for this question.';
    }

    final correct = _correctAnswerText(question);
    final queryTokens = <String>{
      ..._tokenize(question.question),
      ..._tokenize(correct),
    };

    final sentences = raw
        .split(RegExp(r'(?<=[.!?])\s+|\n+'))
        .map((e) => e.trim())
        .where((e) => e.length >= 24)
        .take(420)
        .toList(growable: false);

    if (sentences.isEmpty) {
      final sample = raw.length > 260 ? '${raw.substring(0, 260)}...' : raw;
      return 'Source: $sample\n\nWhy correct: "$correct" appears in this text.';
    }

    String best = sentences.first;
    var bestScore = -1;
    final correctLower = correct.toLowerCase();

    for (final sentence in sentences) {
      final lower = sentence.toLowerCase();
      final sentenceTokens = _tokenize(sentence);
      final overlap = sentenceTokens.intersection(queryTokens).length;
      final containsCorrect = lower.contains(correctLower) ? 4 : 0;
      final score = overlap + containsCorrect;
      if (score > bestScore) {
        bestScore = score;
        best = sentence;
      }
    }

    final excerpt = best.length > 260 ? '${best.substring(0, 260)}...' : best;
    return 'Source: $excerpt\n\nWhy correct: this text supports "$correct".';
  }

  Future<void> _openReviewPanel() async {
    final ordered = _challengeQuestions;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      builder: (context) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.88,
          maxChildSize: 0.96,
          minChildSize: 0.6,
          builder: (context, controller) {
            return SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  Container(
                    width: 52,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Review Questions, Answers, and Explanations',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.builder(
                      controller: controller,
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                      itemCount: ordered.length,
                      itemBuilder: (context, index) {
                        final q = ordered[index];
                        final type = _quizTypeFor(q);
                        final correctAnswer = _correctAnswerText(q);
                        final selectedLabel = _reviewSelectedAnswerLabel(
                          q,
                          index,
                        );
                        final explanation = _buildSourceExplanation(q);
                        final correctLabel = switch (type) {
                          QuizType.flashcard => correctAnswer,
                          QuizType.multipleResponse => correctAnswer,
                          QuizType.trueFalse => correctAnswer,
                          QuizType.fillInTheBlanks => correctAnswer,
                          QuizType.evaluation => correctAnswer,
                          QuizType.matching => correctAnswer,
                          _ =>
                            '${String.fromCharCode(65 + q.correctIndex)}. $correctAnswer',
                        };

                        return Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Q${index + 1} - ${type.label}',
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                                const SizedBox(height: 6),
                                Text(q.question),
                                const SizedBox(height: 10),
                                Text(
                                  'Your answer: $selectedLabel',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Correct answer: $correctLabel',
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 8),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    explanation,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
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
          },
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

  Future<void> _handleRoundCompleted() async {
    final required = widget.requiredCorrectAnswers <= 0
        ? 3
        : widget.requiredCorrectAnswers;
    final passed = _correctCount >= required;

    final retry = await _askTryAgain();
    if (!mounted) {
      return;
    }
    if (retry) {
      _startNewRound();
      return;
    }

    if (passed) {
      setState(() => _isCompletingUnlock = true);
      final unlocked = await LockFlowService.completeUnlock(
        packageName: widget.packageName,
        requiredCorrectAnswers: widget.requiredCorrectAnswers,
        providedCorrectAnswers: _correctCount,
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
        SnackBar(
          content: Text('Unlocked for $_unlockIntervalMinutes minutes.'),
        ),
      );
      await _recordQuizSessionIfNeeded();
      await _clearSessionState();
      final launched = await _launchUnlockedTargetAppIfNeeded();
      if (!launched && _shouldAttemptTargetLaunch && mounted) {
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

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Not enough correct answers yet. Start another round.'),
      ),
    );
    _startNewRound();
  }

  void _clearCurrentInteractionState() {
    _selectedOption = null;
    _selectedMultipleOptions.clear();
    _matchingSelections.clear();
    _typedAnswerController.clear();
    _flashcardRevealed = false;
    _flashcardRemembered = null;
  }

  Future<void> _recordAnswerOutcome({
    required QuestionModel current,
    required Map<String, Object?> answerState,
    required bool isCorrect,
    required String incorrectMessage,
  }) async {
    final questionKey = _questionKey(current, _questionIndex);
    _answerStatesByQuestionKey[questionKey] = answerState;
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
      answerState: answerState,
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

    final reachedEnd = _questionIndex + 1 >= _challengeQuestions.length;

    if (!mounted) {
      return;
    }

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

    if (!isCorrect) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(incorrectMessage)));
    } else {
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
      incorrectMessage: 'Incorrect answer. Keep going and try the next one.',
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
    late final String incorrectMessage;

    if (type == QuizType.fillInTheBlanks) {
      isCorrect = _matchesTypedAnswer(response, current.acceptableAnswers);
      answerState = <String, Object?>{
        'question_type': type.id,
        'typed_answer': response,
        'acceptable_answers': current.acceptableAnswers,
        'is_correct': isCorrect,
      };
      incorrectMessage =
          'Not quite. Check the exact missing word or phrase and keep going.';
    } else if (type == QuizType.evaluation) {
      final score = _scoreEvaluationAnswer(current, response);
      isCorrect = score.isCorrect;
      answerState = <String, Object?>{
        'question_type': type.id,
        'typed_answer': response,
        'matched_keywords': score.matchedKeywords,
        'is_correct': isCorrect,
      };
      incorrectMessage =
          'Your answer missed key lesson points. Review the reference and continue.';
    } else {
      return;
    }

    setState(() => _isSubmitting = true);

    await _recordAnswerOutcome(
      current: current,
      isCorrect: isCorrect,
      incorrectMessage: incorrectMessage,
      answerState: answerState,
    );
  }

  void _toggleMultipleResponseOption(int index) {
    if (_isSubmitting || _isCompletingUnlock) {
      return;
    }
    setState(() {
      if (_selectedMultipleOptions.contains(index)) {
        _selectedMultipleOptions.remove(index);
      } else {
        _selectedMultipleOptions.add(index);
      }
    });
    _persistSessionState();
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
      incorrectMessage:
          'Not quite. Review which choices belong together and keep going.',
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
    if (_isSubmitting || _isCompletingUnlock) {
      return;
    }
    setState(() {
      if (rightIndex == null) {
        _matchingSelections.remove(leftIndex);
      } else {
        _matchingSelections[leftIndex] = rightIndex;
      }
    });
    _persistSessionState();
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
      incorrectMessage:
          'One or more matches are off. Review the pairs and keep going.',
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
    _persistSessionState();
  }

  void _markFlashcardRecall(bool remembered) {
    if (_isSubmitting || _isCompletingUnlock || !_flashcardRevealed) {
      return;
    }
    setState(() => _flashcardRemembered = remembered);
    _persistSessionState();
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
      incorrectMessage: 'Marked for review. Keep going and revisit this card.',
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
    return Column(
      children: [
        ...List.generate(visibleIndices.length, (displayIndex) {
          final optionIndex = visibleIndices[displayIndex];
          final isSelected = _selectedOption == optionIndex;
          final isCorrect = optionIndex == question.correctIndex;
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
            child: Semantics(
              button: true,
              enabled: !_isSubmitting,
              label:
                  'Answer ${String.fromCharCode(65 + displayIndex)}: ${question.options[optionIndex]}',
              child: InkWell(
                onTap: _isSubmitting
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
                        if (showAnswerState)
                          Icon(
                            isCorrect
                                ? Icons.check_circle_rounded
                                : Icons.cancel_rounded,
                            color: isCorrect
                                ? Colors.greenAccent
                                : Colors.redAccent,
                          ),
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
    return Column(
      children: [
        ...visibleIndices.map((optionIndex) {
          final optionText = _optionText(question, optionIndex);
          final isSelected = _selectedOption == optionIndex;
          final isCorrect = optionIndex == question.correctIndex;
          final showAnswerState = _isSubmitting && isSelected;

          Color borderColor = Colors.white24;
          Color background = Colors.white.withValues(alpha: 0.08);
          if (showAnswerState && isCorrect) {
            borderColor = Colors.greenAccent;
            background = Colors.green.withValues(alpha: 0.2);
          } else if (showAnswerState && !isCorrect) {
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
                onPressed: _isSubmitting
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
          final isSelected = _selectedMultipleOptions.contains(optionIndex);
          final isCorrect = correctIndices.contains(optionIndex);
          final showSubmittedState = _isSubmitting;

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
              onTap: _isSubmitting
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
          enabled: !_isSubmitting,
          minLines: isEvaluation ? 5 : 1,
          maxLines: isEvaluation ? 8 : 2,
          textInputAction: TextInputAction.done,
          onChanged: (_) => _persistSessionState(),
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
        ],
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed:
                _isSubmitting || _typedAnswerController.text.trim().isEmpty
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
        ...List.generate(leftItems.length, (leftIndex) {
          final selectedRight = _matchingSelections[leftIndex];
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
                _isSubmitting || _matchingSelections.length < leftItems.length
                ? null
                : _submitMatching,
            icon: const Icon(Icons.done_all_rounded),
            label: const Text('Submit matches'),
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
      final launched = await _launchUnlockedTargetAppIfNeeded();
      if (!launched && _shouldAttemptTargetLaunch && mounted) {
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

  @override
  Widget build(BuildContext context) {
    final emergencyStatus = _emergencyCooldown == null
        ? 'Emergency unlock is available (once per 24h).'
        : 'Emergency unlock cooldown active.';

    if (!_configReady) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_questions.isEmpty || _challengeQuestions.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Unlock by Studying')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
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
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: SizedBox.shrink(),
              ),
              Center(
                child: Text(_emptyStateMessage, textAlign: TextAlign.center),
              ),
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
      canPop: false,
      child: Scaffold(
        body: Container(
          decoration: const BoxDecoration(gradient: AppTheme.primaryGradient),
          child: SafeArea(
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    IconButton(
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
                    FilledButton.tonalIcon(
                      onPressed: _strictQuestionOnlyMode
                          ? null
                          : _openReviewPanel,
                      icon: const Icon(Icons.fact_check_outlined),
                      label: Text(
                        _strictQuestionOnlyMode ? 'Review Locked' : 'Review',
                      ),
                    ),
                  ],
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
                              'Difficulty: ${_selectedDifficulty.toUpperCase()}',
                            ),
                          ),
                          Chip(label: Text('Source: $_sourceScopeLabel')),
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
                  _strictQuestionOnlyMode
                      ? 'Strict lock active: answer the current question to continue.'
                      : emergencyStatus,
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
    try {
      return await NativeChannelService.launchAppByPackage(widget.packageName);
    } catch (_) {
      return false;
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

class _QuizTypeAnimatedHeader extends StatefulWidget {
  const _QuizTypeAnimatedHeader({required this.quizType});

  final QuizType quizType;

  @override
  State<_QuizTypeAnimatedHeader> createState() =>
      _QuizTypeAnimatedHeaderState();
}

class _QuizTypeAnimatedHeaderState extends State<_QuizTypeAnimatedHeader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _durationForType(widget.quizType),
    )..repeat(reverse: _reverseForType(widget.quizType));
  }

  @override
  void didUpdateWidget(covariant _QuizTypeAnimatedHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.quizType != widget.quizType) {
      _controller
        ..duration = _durationForType(widget.quizType)
        ..reset()
        ..repeat(reverse: _reverseForType(widget.quizType));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Duration _durationForType(QuizType type) {
    switch (type) {
      case QuizType.identification:
        return const Duration(milliseconds: 1200);
      case QuizType.trueFalse:
        return const Duration(milliseconds: 1100);
      case QuizType.flashcard:
        return const Duration(milliseconds: 1400);
      case QuizType.multipleChoice:
        return const Duration(milliseconds: 1000);
      case QuizType.fillInTheBlanks:
        return const Duration(milliseconds: 1300);
      case QuizType.matching:
        return const Duration(milliseconds: 1250);
      case QuizType.multipleResponse:
        return const Duration(milliseconds: 950);
      case QuizType.evaluation:
        return const Duration(milliseconds: 1500);
    }
  }

  bool _reverseForType(QuizType type) {
    return type != QuizType.trueFalse;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        final cs = Theme.of(context).colorScheme;
        final labelStyle = Theme.of(context).textTheme.labelMedium;

        Widget visual;
        switch (widget.quizType) {
          case QuizType.identification:
            final scale = 0.9 + (t * 0.22);
            visual = Transform.scale(
              scale: scale,
              child: Icon(Icons.search_rounded, color: cs.primary, size: 22),
            );
            break;
          case QuizType.trueFalse:
            final trueSide = t < 0.5;
            visual = AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              transitionBuilder: (child, animation) {
                return ScaleTransition(scale: animation, child: child);
              },
              child: Container(
                key: ValueKey<bool>(trueSide),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: trueSide
                      ? Colors.green.withValues(alpha: 0.16)
                      : Colors.red.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(trueSide ? 'TRUE' : 'FALSE', style: labelStyle),
              ),
            );
            break;
          case QuizType.flashcard:
            final angle = (t - 0.5) * 0.26;
            visual = Transform.rotate(
              angle: angle,
              child: Icon(Icons.style_rounded, color: cs.primary, size: 22),
            );
            break;
          case QuizType.multipleChoice:
            final active = (t * 3).floor().clamp(0, 2);
            visual = Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(3, (i) {
                return Container(
                  width: 7,
                  height: 7,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    color: i == active
                        ? cs.primary
                        : cs.primary.withValues(alpha: 0.28),
                    shape: BoxShape.circle,
                  ),
                );
              }),
            );
            break;
          case QuizType.fillInTheBlanks:
            final width = 12 + (t * 10);
            visual = Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(3, (i) {
                return Container(
                  width: width,
                  height: 3,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.75 - (i * 0.15)),
                    borderRadius: BorderRadius.circular(2),
                  ),
                );
              }),
            );
            break;
          case QuizType.matching:
            final offset = (t - 0.5) * 9;
            visual = SizedBox(
              width: 38,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(width: 18, height: 2, color: cs.primary),
                  Transform.translate(
                    offset: Offset(-offset, 0),
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: cs.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Transform.translate(
                    offset: Offset(offset, 0),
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
            break;
          case QuizType.multipleResponse:
            final progress = Curves.easeOut.transform(t);
            visual = Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(2, (i) {
                final visible = progress > (i * 0.3);
                return AnimatedOpacity(
                  duration: const Duration(milliseconds: 160),
                  opacity: visible ? 1 : 0.25,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Icon(
                      Icons.check_rounded,
                      size: 16,
                      color: visible
                          ? cs.primary
                          : cs.primary.withValues(alpha: 0.25),
                    ),
                  ),
                );
              }),
            );
            break;
          case QuizType.evaluation:
            final h1 = 6 + (t * 6);
            final h2 = 10 + (t * 10);
            final h3 = 8 + (t * 8);
            visual = Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(width: 4, height: h1, color: cs.primary),
                const SizedBox(width: 3),
                Container(width: 4, height: h2, color: cs.secondary),
                const SizedBox(width: 3),
                Container(width: 4, height: h3, color: cs.tertiary),
              ],
            );
            break;
        }

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              visual,
              const SizedBox(width: 8),
              Text(widget.quizType.label, style: labelStyle),
            ],
          ),
        );
      },
    );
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
