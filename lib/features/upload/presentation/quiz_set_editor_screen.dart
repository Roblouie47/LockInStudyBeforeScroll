import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/db/database_helper.dart';
import '../../../core/models/models.dart';
import '../../../core/models/quiz_type.dart';
import '../../../core/services/achievement_service.dart';
import '../../../core/services/achievement_unlock_feedback_service.dart';
import '../../../core/services/locked_app_quiz_service.dart';
import '../../../core/services/note_to_quiz_service.dart';
import '../../../core/services/operational_event_service.dart';
import '../../../core/services/quiz_action_ad_service.dart';
import '../../../core/services/quiz_generation_feedback_service.dart';
import '../../../core/services/quiz_generation_follow_up_service.dart';
import '../../../core/services/quiz_generator_service.dart';
import '../../../core/services/source_file_quiz_set_config_service.dart';
import '../../../core/services/study_file_integrity_service.dart';

enum _QuestionSortMode { quizType, questionAZ }

class _PreparedQuizSetDraft {
  const _PreparedQuizSetDraft({
    required this.updatedFile,
    required this.config,
  });

  final StudyFileModel updatedFile;
  final SourceFileQuizSetConfig config;
}

enum _UnsavedQuizSetExitAction { discard, saveAndRegenerate }

class _QuizSetEditorSavedSnapshot {
  const _QuizSetEditorSavedSnapshot({
    required this.file,
    required this.comparisonConfig,
    required this.persistedConfig,
    required this.hasManualQuestionOverrides,
    required this.questions,
  });

  final StudyFileModel file;
  final SourceFileQuizSetConfig comparisonConfig;
  final SourceFileQuizSetConfig? persistedConfig;
  final bool hasManualQuestionOverrides;
  final List<QuestionModel> questions;
}

class QuizSetEditorScreen extends StatefulWidget {
  const QuizSetEditorScreen({
    super.key,
    required this.initialFile,
    this.adGateOverride,
    this.onRegenerateQuizSet,
  });

  final StudyFileModel initialFile;
  final Future<QuizAdGateResult> Function(
    BuildContext context,
    QuizAdAction action,
  )?
  adGateOverride;
  final Future<void> Function(QuizGenerationConfig config)? onRegenerateQuizSet;

  @override
  State<QuizSetEditorScreen> createState() => _QuizSetEditorScreenState();
}

class _QuizSetEditorScreenState extends State<QuizSetEditorScreen> {
  static const double _actionButtonHeight = 72;
  static const double _actionButtonRadius = 20;

  final _db = DatabaseHelper.instance;
  final _quizService = NoteToQuizService();
  final _previewGenerator = QuizGeneratorService();
  final _configService = const SourceFileQuizSetConfigService();
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _fileNameController;
  late final TextEditingController _fileTypeController;
  late final TextEditingController _extractedTextController;
  final TextEditingController _searchController = TextEditingController();

  bool _loading = true;
  bool _saveAndRegenerateInProgress = false;
  bool _allowImmediatePop = false;
  bool _dirtyHint = false;
  bool _savingSet = false;
  bool _regeneratingSet = false;
  bool _didChange = false;
  bool _configLoaded = false;
  bool _hasManualQuestionOverrides = false;
  bool _showValidationErrors = false;
  bool _quizTypeSelectionTouched = false;

  late StudyFileModel _currentFile;
  List<QuestionModel> _questions = const [];
  LockedAppQuizScoreSummary _scoreSummary = LockedAppQuizScoreSummary.empty;
  QuizType? _selectedType;
  _QuestionSortMode _sortMode = _QuestionSortMode.quizType;
  String _difficulty = 'medium';
  Set<QuizType> _enabledQuizTypes = <QuizType>{};
  Map<QuizType, int> _questionCountByType = <QuizType, int>{};
  _QuizSetEditorSavedSnapshot? _lastSavedSnapshot;

  @override
  void initState() {
    super.initState();
    _currentFile = widget.initialFile;
    _fileNameController = TextEditingController(text: _currentFile.fileName);
    _fileTypeController = TextEditingController(text: _currentFile.fileType);
    _extractedTextController = TextEditingController(
      text: _currentFile.extractedText,
    );
    _loadQuestions();
  }

  @override
  void dispose() {
    _fileNameController.dispose();
    _fileTypeController.dispose();
    _extractedTextController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadQuestions() async {
    setState(() => _loading = true);
    final rows = await _db.getQuestionsBySourceFile(_currentFile.fileName);
    final scoreSummary = await LockedAppQuizService.loadSourceFileScoreSummary(
      _currentFile.fileName,
    );
    SourceFileQuizSetConfig? storedConfig;
    bool? storedManualOverrides;
    if (!_configLoaded) {
      storedConfig = await _configService.loadForFile(_currentFile);
      storedManualOverrides = await _configService.hasManualQuestionOverrides(
        _currentFile,
      );
    }
    if (!mounted) {
      return;
    }
    final resolvedConfig = !_configLoaded
        ? _configService.resolveForFile(
            file: _currentFile,
            questions: rows,
            storedConfig: storedConfig,
          )
        : null;
    setState(() {
      _questions = rows;
      _scoreSummary = scoreSummary;
      if (resolvedConfig != null) {
        _applyStoredConfig(resolvedConfig);
        _configLoaded = true;
      }
      if (storedManualOverrides != null) {
        _hasManualQuestionOverrides = storedManualOverrides;
      }
      _loading = false;
    });
    if (_lastSavedSnapshot == null) {
      _captureSavedSnapshot(
        comparisonConfig:
            resolvedConfig ?? _currentQuizSetConfig(forPersistence: true),
        persistedConfig: storedConfig,
        hasManualQuestionOverrides:
            storedManualOverrides ?? _hasManualQuestionOverrides,
        questions: rows,
      );
    }
  }

  void _applyStoredConfig(SourceFileQuizSetConfig config) {
    _difficulty = config.difficulty;
    _enabledQuizTypes = Set<QuizType>.from(config.quizTypes);
    _questionCountByType = Map<QuizType, int>.from(config.questionCountByType);
    _quizTypeSelectionTouched = false;
  }

  String _normalizedFileType(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? 'text' : trimmed;
  }

  StudyFileModel _pendingFileFromControllers() {
    return StudyFileModel(
      id: _currentFile.id,
      fileName: _fileNameController.text.trim(),
      fileType: _normalizedFileType(_fileTypeController.text),
      extractedText: _extractedTextController.text.trim(),
      createdAt: _currentFile.createdAt,
      extractedImages: _currentFile.extractedImages,
    );
  }

  Object? _canonicalJsonValue(Object? value) {
    if (value is Map) {
      final sortedKeys = value.keys.map((key) => '$key').toList(growable: false)
        ..sort();
      return <String, Object?>{
        for (final key in sortedKeys)
          key: _canonicalJsonValue(value[key] ?? value['$key']),
      };
    }
    if (value is List) {
      return value.map(_canonicalJsonValue).toList(growable: false);
    }
    return value;
  }

  String _questionSnapshotKey(QuestionModel question) {
    return jsonEncode(<String, Object?>{
      'note_id': question.noteId,
      'question': question.question.trim(),
      'options': question.options.map((option) => option.trim()).toList(),
      'correct_index': question.correctIndex,
      'difficulty': question.difficulty.trim().toLowerCase(),
      'source_file': (question.sourceFile ?? '').trim(),
      'question_type': question.questionTypeId ?? inferQuizType(question).id,
      'answer_payload': _canonicalJsonValue(question.answerPayload),
      'trace_payload': _canonicalJsonValue(question.traceability?.toMap()),
    });
  }

  List<String> _questionSnapshotKeys(Iterable<QuestionModel> questions) {
    final keys = questions.map(_questionSnapshotKey).toList(growable: false)
      ..sort();
    return keys;
  }

  bool _configsEqual(
    SourceFileQuizSetConfig left,
    SourceFileQuizSetConfig right,
  ) {
    if (left.difficulty != right.difficulty) {
      return false;
    }

    final leftTypes =
        left.quizTypes.map((type) => type.id).toList(growable: false)..sort();
    final rightTypes =
        right.quizTypes.map((type) => type.id).toList(growable: false)..sort();
    if (leftTypes.length != rightTypes.length) {
      return false;
    }
    for (var i = 0; i < leftTypes.length; i++) {
      if (leftTypes[i] != rightTypes[i]) {
        return false;
      }
    }

    final allTypes = <QuizType>{
      ...left.questionCountByType.keys,
      ...right.questionCountByType.keys,
    };
    for (final type in allTypes) {
      if ((left.questionCountByType[type] ?? 0) !=
          (right.questionCountByType[type] ?? 0)) {
        return false;
      }
    }
    return true;
  }

  bool _savedSnapshotMatchesCurrent(_QuizSetEditorSavedSnapshot snapshot) {
    final pendingFile = _pendingFileFromControllers();
    if (snapshot.file.fileName.trim() != pendingFile.fileName ||
        _normalizedFileType(snapshot.file.fileType) != pendingFile.fileType ||
        snapshot.file.extractedText.trim() != pendingFile.extractedText) {
      return false;
    }
    if (!_configsEqual(
      snapshot.comparisonConfig,
      _currentQuizSetConfig(forPersistence: true),
    )) {
      return false;
    }
    final savedKeys = _questionSnapshotKeys(snapshot.questions);
    final currentKeys = _questionSnapshotKeys(_questions);
    if (savedKeys.length != currentKeys.length) {
      return false;
    }
    for (var i = 0; i < savedKeys.length; i++) {
      if (savedKeys[i] != currentKeys[i]) {
        return false;
      }
    }
    return true;
  }

  bool get _hasUnsavedChanges {
    final snapshot = _lastSavedSnapshot;
    if (_loading || !_dirtyHint || snapshot == null) {
      return false;
    }
    return !_savedSnapshotMatchesCurrent(snapshot);
  }

  bool get _saveAndRegenerateBusy =>
      _saveAndRegenerateInProgress || _savingSet || _regeneratingSet;

  bool get _canSaveAndRegenerate =>
      _hasUnsavedChanges && !_saveAndRegenerateBusy;

  void _captureSavedSnapshot({
    required SourceFileQuizSetConfig comparisonConfig,
    required SourceFileQuizSetConfig? persistedConfig,
    required bool hasManualQuestionOverrides,
    required List<QuestionModel> questions,
  }) {
    _lastSavedSnapshot = _QuizSetEditorSavedSnapshot(
      file: _currentFile,
      comparisonConfig: SourceFileQuizSetConfig(
        difficulty: comparisonConfig.difficulty,
        quizTypes: Set<QuizType>.from(comparisonConfig.quizTypes),
        questionCountByType: Map<QuizType, int>.from(
          comparisonConfig.questionCountByType,
        ),
      ),
      persistedConfig: persistedConfig == null
          ? null
          : SourceFileQuizSetConfig(
              difficulty: persistedConfig.difficulty,
              quizTypes: Set<QuizType>.from(persistedConfig.quizTypes),
              questionCountByType: Map<QuizType, int>.from(
                persistedConfig.questionCountByType,
              ),
            ),
      hasManualQuestionOverrides: hasManualQuestionOverrides,
      questions: List<QuestionModel>.from(questions),
    );
    _dirtyHint = false;
  }

  void _markDirty() {
    if (_dirtyHint) {
      return;
    }
    if (mounted) {
      setState(() => _dirtyHint = true);
    } else {
      _dirtyHint = true;
    }
  }

  Set<QuizType> _effectiveQuizTypesForPersistence() {
    if (_enabledQuizTypes.isNotEmpty) {
      return Set<QuizType>.from(_enabledQuizTypes);
    }
    if (_quizTypeSelectionTouched) {
      return <QuizType>{};
    }

    final inferredTypes = _questionTypeCounts.keys.toSet();
    if (inferredTypes.isNotEmpty) {
      return inferredTypes;
    }
    return <QuizType>{};
  }

  SourceFileQuizSetConfig _currentQuizSetConfig({bool forPersistence = false}) {
    final enabledTypes = forPersistence
        ? _effectiveQuizTypesForPersistence()
        : Set<QuizType>.from(_enabledQuizTypes);
    final normalizedCounts = _configService.normalizeQuestionCountByType(
      quizTypes: enabledTypes,
      rawCounts: _questionCountByType,
      questions: _questions,
    );
    return SourceFileQuizSetConfig(
      difficulty: _difficulty,
      quizTypes: enabledTypes,
      questionCountByType: normalizedCounts,
    );
  }

  SourceFileQuizSetConfig _canonicalQuestionBackedConfig() {
    final currentCounts = _questionTypeCounts;
    return SourceFileQuizSetConfig(
      difficulty: _difficulty,
      quizTypes: currentCounts.keys.toSet(),
      questionCountByType: currentCounts,
    );
  }

  Future<void> _persistQuestionSetAsCanonicalSource() async {
    final canonicalConfig = _canonicalQuestionBackedConfig();
    if (mounted) {
      setState(() {
        _enabledQuizTypes = Set<QuizType>.from(canonicalConfig.quizTypes);
        _questionCountByType = Map<QuizType, int>.from(
          canonicalConfig.questionCountByType,
        );
        _quizTypeSelectionTouched = true;
        _hasManualQuestionOverrides = true;
      });
    } else {
      _enabledQuizTypes = Set<QuizType>.from(canonicalConfig.quizTypes);
      _questionCountByType = Map<QuizType, int>.from(
        canonicalConfig.questionCountByType,
      );
      _quizTypeSelectionTouched = true;
      _hasManualQuestionOverrides = true;
    }
    await _configService.saveForFile(_currentFile, canonicalConfig);
    await _configService.setManualQuestionOverrides(_currentFile, value: true);
  }

  QuestionModel _questionForPersistence(
    QuestionModel question, {
    int? id,
    String? sourceFile,
  }) {
    return QuestionModel(
      id: id,
      noteId: question.noteId,
      question: question.question,
      options: List<String>.from(question.options),
      correctIndex: question.correctIndex,
      difficulty: question.difficulty,
      sourceFile: sourceFile ?? question.sourceFile,
      traceability: question.traceability,
      questionTypeId: question.questionTypeId,
      answerPayload: question.answerPayload == null
          ? null
          : Map<String, Object?>.from(question.answerPayload!),
    );
  }

  Future<bool> _restoreLastSavedSnapshot() async {
    final snapshot = _lastSavedSnapshot;
    if (snapshot == null) {
      return true;
    }

    try {
      final currentFileId = _currentFile.id ?? snapshot.file.id;
      if (currentFileId != null) {
        final restored = await _db.updateStudyFileQuizSet(
          id: currentFileId,
          oldFileName: _currentFile.fileName,
          fileName: snapshot.file.fileName,
          fileType: snapshot.file.fileType,
          extractedText: snapshot.file.extractedText,
        );
        if (!restored) {
          _showEditorMessage(
            "We couldn't discard these quiz set changes right now. Please try again.",
            isError: true,
          );
          return false;
        }
      }

      final sourceFile = snapshot.file.fileName;
      final currentQuestions = await _db.getQuestionsBySourceFile(sourceFile);
      final currentById = <int, QuestionModel>{
        for (final question in currentQuestions)
          if (question.id != null) question.id!: question,
      };
      final savedById = <int, QuestionModel>{
        for (final question in snapshot.questions)
          if (question.id != null) question.id!: question,
      };

      for (final entry in currentById.entries) {
        if (savedById.containsKey(entry.key)) {
          continue;
        }
        final deleted = await _db.deleteQuestionById(
          entry.key,
          sourceFile: sourceFile,
        );
        if (!deleted) {
          _showEditorMessage(
            "We couldn't discard these quiz set changes right now. Please try again.",
            isError: true,
          );
          return false;
        }
      }

      for (final question in snapshot.questions) {
        final id = question.id;
        if (id != null && currentById.containsKey(id)) {
          final restoredQuestion = _questionForPersistence(
            question,
            id: id,
            sourceFile: sourceFile,
          );
          if (_questionSnapshotKey(currentById[id]!) ==
              _questionSnapshotKey(restoredQuestion)) {
            continue;
          }
          final updated = await _db.updateQuestion(restoredQuestion);
          if (!updated) {
            _showEditorMessage(
              "We couldn't discard these quiz set changes right now. Please try again.",
              isError: true,
            );
            return false;
          }
          continue;
        }

        await _db.insertQuestions([
          _questionForPersistence(question, sourceFile: sourceFile),
        ]);
      }

      if (snapshot.persistedConfig != null) {
        await _configService.saveForFile(
          snapshot.file,
          snapshot.persistedConfig!,
        );
      } else {
        await _configService.removeForFile(snapshot.file);
      }
      await _configService.setManualQuestionOverrides(
        snapshot.file,
        value: snapshot.hasManualQuestionOverrides,
      );

      if (!mounted) {
        return true;
      }

      setState(() {
        _currentFile = snapshot.file;
        _fileNameController.text = snapshot.file.fileName;
        _fileTypeController.text = snapshot.file.fileType;
        _extractedTextController.text = snapshot.file.extractedText;
        _questions = List<QuestionModel>.from(snapshot.questions);
        _applyStoredConfig(snapshot.comparisonConfig);
        _hasManualQuestionOverrides = snapshot.hasManualQuestionOverrides;
        _dirtyHint = false;
        _showValidationErrors = false;
      });
      return true;
    } catch (error, stackTrace) {
      await _logUnexpectedEditorFailure(
        stage: 'discard_quiz_set_changes',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        _showEditorMessage(
          "We couldn't discard these quiz set changes right now. Please try again.",
          isError: true,
        );
      }
      return false;
    }
  }

  Future<_UnsavedQuizSetExitAction?> _showUnsavedChangesDialog() {
    return showDialog<_UnsavedQuizSetExitAction>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Unsaved changes'),
          content: const Text(
            'Do you want to discard these changes or save and regenerate this quiz set first?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(
                dialogContext,
              ).pop(_UnsavedQuizSetExitAction.discard),
              child: const Text('Discard'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(
                dialogContext,
              ).pop(_UnsavedQuizSetExitAction.saveAndRegenerate),
              child: const Text('Save and Regenerate'),
            ),
          ],
        );
      },
    );
  }

  Future<bool> _resolveExitRequest() async {
    if (_saveAndRegenerateBusy) {
      return false;
    }
    if (!_hasUnsavedChanges) {
      return true;
    }

    final action = await _showUnsavedChangesDialog();
    switch (action) {
      case _UnsavedQuizSetExitAction.discard:
        return _restoreLastSavedSnapshot();
      case _UnsavedQuizSetExitAction.saveAndRegenerate:
        return _regenerateQuizSet();
      case null:
        return false;
    }
  }

  Future<void> _handleBackButtonPressed() async {
    final shouldPop = await _resolveExitRequest();
    if (!shouldPop || !mounted) {
      return;
    }
    await _popEditor();
  }

  Future<void> _popEditor() async {
    if (!mounted) {
      return;
    }
    setState(() => _allowImmediatePop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) {
      Navigator.of(context).pop(_didChange);
    }
  }

  String _normalizedQuestionToken(String value) {
    return value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String _questionCorrectAnswer(QuestionModel question) {
    if (question.correctIndex >= 0 &&
        question.correctIndex < question.options.length) {
      return question.options[question.correctIndex];
    }
    return '';
  }

  String _questionContentIdentity(QuestionModel question) {
    final type = inferQuizType(question);
    final base = <String>[
      type.id,
      _normalizedQuestionToken(question.question),
      _normalizedQuestionToken(_questionCorrectAnswer(question)),
      ...question.options.map(_normalizedQuestionToken),
    ];
    if (type == QuizType.matching) {
      base.addAll(
        question.matchingPairs.map(
          (pair) =>
              '${_normalizedQuestionToken(pair['left'] ?? '')}=>${_normalizedQuestionToken(pair['right'] ?? '')}',
        ),
      );
    }
    if (type == QuizType.multipleResponse) {
      base.add(question.correctIndices.join(','));
    }
    if (type == QuizType.flashcard) {
      base
        ..add(_normalizedQuestionToken(question.flashcardFront ?? ''))
        ..add(_normalizedQuestionToken(question.flashcardBack ?? ''));
    }
    if (type == QuizType.fillInTheBlanks) {
      final acceptableAnswers = question.acceptableAnswers..sort();
      base.addAll(acceptableAnswers.map(_normalizedQuestionToken));
    }
    if (type == QuizType.evaluation) {
      base.add(
        _normalizedQuestionToken(question.evaluationReferenceAnswer ?? ''),
      );
    }
    return base.join('|');
  }

  Set<String> _questionDedupKeys(QuestionModel question) {
    final keys = <String>{};
    final typeId = inferQuizType(question).id;
    final trace = question.traceability;
    final metadata = trace?.metadata ?? const <String, Object?>{};
    final stableIds = <String>{
      '${metadata['canonical_entry_id'] ?? ''}',
      '${metadata['record_id'] ?? ''}',
      '${metadata['source_record_id'] ?? ''}',
      '${metadata['parsed_item_id'] ?? ''}',
      '${metadata['source_item_id'] ?? ''}',
      '${trace?.parsedItemId ?? ''}',
    };
    for (final value in stableIds) {
      final normalized = _normalizedQuestionToken(value);
      if (normalized.isNotEmpty) {
        keys.add('$typeId|trace|$normalized');
      }
    }
    final contentIdentity = _questionContentIdentity(question);
    if (contentIdentity.isNotEmpty) {
      keys.add('$typeId|content|$contentIdentity');
    }
    return keys;
  }

  Future<void> _reconcileManualQuestionOverridesAfterRegenerate({
    required _PreparedQuizSetDraft draft,
    required List<QuestionModel> preservedQuestions,
  }) async {
    final selectedTypes = Set<QuizType>.from(draft.config.quizTypes);
    final targetCounts =
        Map<QuizType, int>.from(draft.config.questionCountByType)..removeWhere(
          (type, count) => !selectedTypes.contains(type) || count <= 0,
        );
    final preservedIds = preservedQuestions
        .map((question) => question.id)
        .whereType<int>()
        .toSet();
    final allQuestions = await _db.getQuestionsBySourceFile(
      draft.updatedFile.fileName,
    );
    final generatedQuestions = allQuestions
        .where((question) => !preservedIds.contains(question.id))
        .toList(growable: false);
    final keptIds = <int>{};
    final seenGeneratedKeys = <String>{};

    void rememberQuestion(QuestionModel question) {
      final id = question.id;
      if (id != null) {
        keptIds.add(id);
      }
      seenGeneratedKeys.addAll(_questionDedupKeys(question));
    }

    bool canKeepGeneratedQuestion(QuestionModel question) {
      final keys = _questionDedupKeys(question);
      return keys.isEmpty || !keys.any(seenGeneratedKeys.contains);
    }

    final orderedTypes = <QuizType>[
      ...studyQuizTypes().where(selectedTypes.contains),
      ...selectedTypes.where((type) => !studyQuizTypes().contains(type)),
    ];

    for (final type in orderedTypes) {
      final targetCount = targetCounts[type] ?? 0;
      if (targetCount <= 0) {
        continue;
      }

      var keptForType = 0;
      final preservedForType = preservedQuestions
          .where((question) => inferQuizType(question) == type)
          .toList(growable: false);
      for (final question in preservedForType) {
        if (keptForType >= targetCount) {
          break;
        }
        rememberQuestion(question);
        keptForType++;
      }

      if (keptForType >= targetCount) {
        continue;
      }

      final generatedForType = generatedQuestions
          .where((question) => inferQuizType(question) == type)
          .toList(growable: false);
      for (final question in generatedForType) {
        if (keptForType >= targetCount) {
          break;
        }
        if (!canKeepGeneratedQuestion(question)) {
          continue;
        }
        rememberQuestion(question);
        keptForType++;
      }
    }

    for (final question in allQuestions) {
      final id = question.id;
      if (id == null || keptIds.contains(id)) {
        continue;
      }
      await _db.deleteQuestionById(id, sourceFile: draft.updatedFile.fileName);
    }
  }

  void _toggleQuizType(QuizType type, bool enabled) {
    setState(() {
      _dirtyHint = true;
      _quizTypeSelectionTouched = true;
      if (enabled) {
        _enabledQuizTypes.add(type);
        _questionCountByType[type] =
            _questionCountByType[type] ??
            (_questionTypeCounts[type]?.clamp(1, 25) ?? 3);
      } else {
        _enabledQuizTypes.remove(type);
        _questionCountByType.remove(type);
      }
    });
  }

  void _syncRecoveredConfigIfNeeded(SourceFileQuizSetConfig config) {
    final shouldRecoverSelection =
        !_quizTypeSelectionTouched &&
        _enabledQuizTypes.isEmpty &&
        config.quizTypes.isNotEmpty;

    if (!shouldRecoverSelection) {
      return;
    }

    setState(() {
      _enabledQuizTypes = Set<QuizType>.from(config.quizTypes);
      _questionCountByType = Map<QuizType, int>.from(
        config.questionCountByType,
      );
    });
  }

  Future<_PreparedQuizSetDraft?> _prepareQuizSetDraft({
    bool ignoreUnifiedFlowGuard = false,
  }) async {
    if (_savingSet ||
        _regeneratingSet ||
        (_saveAndRegenerateInProgress && !ignoreUnifiedFlowGuard)) {
      return null;
    }

    // Ensure the latest field edits are committed before reading controllers.
    FocusManager.instance.primaryFocus?.unfocus();

    if (_currentFile.id == null) {
      _showEditorMessage(
        'This quiz set record is missing. Reopen it from Upload and try again.',
        isError: true,
      );
      return null;
    }

    final pendingFile = _pendingFileFromControllers();
    final nextFileName = pendingFile.fileName;
    final nextFileType = pendingFile.fileType;
    final nextExtractedText = pendingFile.extractedText;
    final config = _currentQuizSetConfig(forPersistence: true);
    _syncRecoveredConfigIfNeeded(config);

    if (!_showValidationErrors && mounted) {
      setState(() => _showValidationErrors = true);
    }

    final missingFields = _missingRequiredFieldsForSave(
      quizSetName: nextFileName,
      extractedText: nextExtractedText,
      quizTypes: config.quizTypes,
      questionCountByType: config.questionCountByType,
    );
    if (missingFields.isNotEmpty) {
      _formKey.currentState?.validate();
      _showEditorMessage(
        missingFields.length == 1
            ? 'Required field missing: ${missingFields.first}.'
            : 'Required fields missing: ${missingFields.join(', ')}.',
        isError: true,
      );
      return null;
    }

    final validation = _configService.validate(
      extractedText: nextExtractedText,
      quizTypes: config.quizTypes,
      questionCountByType: config.questionCountByType,
    );
    if (!validation.isValid) {
      _showEditorMessage(
        validation.message ?? 'Check your quiz set settings.',
        isError: true,
      );
      return null;
    }

    List<StudyFileModel> existingFiles;
    try {
      existingFiles = await _db.getStudyFiles();
    } catch (error, stackTrace) {
      await _logUnexpectedEditorFailure(
        stage: 'save_quiz_set_load_files',
        error: error,
        stackTrace: stackTrace,
      );
      _showEditorMessage(
        _quizSetSaveFailureMessageForError(error),
        isError: true,
      );
      return null;
    }
    if (StudyFileIntegrityService.hasConflictingFileName(
      files: existingFiles,
      nextFileName: nextFileName,
      excludingId: _currentFile.id,
    )) {
      _showEditorMessage(
        'This quiz set name is already in use. Choose a different name.',
        isError: true,
      );
      return null;
    }

    return _PreparedQuizSetDraft(
      updatedFile: StudyFileModel(
        id: _currentFile.id,
        fileName: nextFileName,
        fileType: nextFileType,
        extractedText: nextExtractedText,
        createdAt: _currentFile.createdAt,
        extractedImages: _currentFile.extractedImages,
      ),
      config: config,
    );
  }

  Future<bool> _persistQuizSetInfo({
    required bool showSuccessMessage,
    _PreparedQuizSetDraft? preparedDraft,
    bool reloadQuestionsAfterSave = true,
  }) async {
    if (_savingSet || _regeneratingSet) {
      return false;
    }

    final draft = preparedDraft ?? await _prepareQuizSetDraft();
    if (draft == null) {
      return false;
    }

    if (!mounted) {
      return false;
    }

    setState(() => _savingSet = true);

    try {
      final updated = await _db.updateStudyFileQuizSet(
        id: _currentFile.id!,
        oldFileName: _currentFile.fileName,
        fileName: draft.updatedFile.fileName,
        fileType: draft.updatedFile.fileType,
        extractedText: draft.updatedFile.extractedText,
      );

      if (!updated) {
        _showEditorMessage(
          "We couldn't finish saving this quiz set right now. Please try again.",
          isError: true,
        );
        return false;
      }

      await _configService.saveForFile(draft.updatedFile, draft.config);

      if (!mounted) {
        return false;
      }

      setState(() {
        _currentFile = draft.updatedFile;
      });
      await AchievementService.instance.recordQuizSetEditedSaved();
      if (mounted) {
        unawaited(
          AchievementUnlockFeedbackService.checkAndNotify(
            context,
            trigger: 'quiz_set_saved',
          ),
        );
      }

      var refreshHadError = false;
      if (reloadQuestionsAfterSave) {
        refreshHadError = await _runEditorFollowUpSteps(
          stagePrefix: 'save_quiz_set',
          steps: {'reload_questions': _loadQuestions},
        );
      }

      if (!mounted) {
        return false;
      }

      if (showSuccessMessage) {
        _showEditorMessage(
          refreshHadError
              ? 'Quiz set settings saved. Reopen this screen if the latest questions are not visible yet.'
              : 'Quiz set settings saved. Regenerate to apply new quiz types or counts.',
        );
      }
      if (_showValidationErrors && mounted) {
        setState(() => _showValidationErrors = false);
      }
      return true;
    } catch (error, stackTrace) {
      await _logUnexpectedEditorFailure(
        stage: 'save_quiz_set',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        _showEditorMessage(
          _quizSetSaveFailureMessageForError(error),
          isError: true,
        );
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _savingSet = false);
      }
    }
  }

  List<String> _missingRequiredFieldsForSave({
    required String quizSetName,
    required String extractedText,
    required Set<QuizType> quizTypes,
    required Map<QuizType, int> questionCountByType,
  }) {
    final missing = <String>[];

    if (quizSetName.trim().isEmpty) {
      missing.add('Quiz set name');
    }
    if (extractedText.trim().isEmpty) {
      missing.add('Extracted source text');
    }
    if (quizTypes.isEmpty) {
      missing.add('Quiz types');
    } else {
      final missingTypeCounts = quizTypes
          .where((type) => (questionCountByType[type] ?? 0) <= 0)
          .map((type) => 'Question count for ${type.label}')
          .toList(growable: false);
      missing.addAll(missingTypeCounts);
    }

    return missing;
  }

  Future<bool> _regenerateQuizSet() async {
    if (_saveAndRegenerateBusy || !_hasUnsavedChanges) {
      return false;
    }

    if (mounted) {
      setState(() => _saveAndRegenerateInProgress = true);
    } else {
      _saveAndRegenerateInProgress = true;
    }

    try {
      final draft = await _prepareQuizSetDraft(ignoreUnifiedFlowGuard: true);
      if (draft == null) {
        return false;
      }

      final gateResult = widget.adGateOverride != null
          ? await widget.adGateOverride!(context, QuizAdAction.generateQuiz)
          : await QuizActionAdService.requireAccess(
              context,
              action: QuizAdAction.generateQuiz,
            );
      if (!gateResult.granted) {
        _showEditorMessage(gateResult.message, isError: true);
        return false;
      }

      final saved = await _persistQuizSetInfo(
        showSuccessMessage: false,
        preparedDraft: draft,
        reloadQuestionsAfterSave: false,
      );
      if (!saved || !mounted) {
        return false;
      }

      final preserveManualOverrides = _hasManualQuestionOverrides;
      final preservedQuestions = preserveManualOverrides
          ? await _db.getQuestionsBySourceFile(draft.updatedFile.fileName)
          : const <QuestionModel>[];
      if (!mounted) {
        return false;
      }

      setState(() => _regeneratingSet = true);

      final preview = _previewGenerator.buildPreviewSync(
        noteText: draft.updatedFile.extractedText,
        targetCount: draft.config.totalQuestionCount + 2,
        quizTypes: draft.config.quizTypes,
        difficulty: draft.config.difficulty,
        preserveSourceWording: true,
      );

      final generationConfig = QuizGenerationConfig(
        title: draft.updatedFile.fileName,
        rawNoteText: draft.updatedFile.extractedText,
        sourceFileNameOverride: draft.updatedFile.fileName,
        sourceFileTypeOverride: draft.updatedFile.fileType,
        difficulty: draft.config.difficulty == 'exact'
            ? 'medium'
            : draft.config.difficulty,
        exactMode: draft.config.difficulty == 'exact',
        quizTypes: draft.config.quizTypes,
        questionCountByType: draft.config.questionCountByType,
        preparedPreview: preview,
        replaceExistingSourceQuestions: !preserveManualOverrides,
      );

      if (widget.onRegenerateQuizSet != null) {
        await widget.onRegenerateQuizSet!(generationConfig);
      } else {
        await _quizService.createQuestionsAndSaveWithConfig(
          config: generationConfig,
        );
      }

      if (preserveManualOverrides) {
        await _reconcileManualQuestionOverridesAfterRegenerate(
          draft: draft,
          preservedQuestions: preservedQuestions,
        );
      }

      final refreshHadError = await _runEditorFollowUpSteps(
        stagePrefix: 'regenerate_quiz_set',
        steps: {'reload_questions': _loadQuestions},
      );
      if (!mounted) {
        return false;
      }

      _captureSavedSnapshot(
        comparisonConfig: draft.config,
        persistedConfig: draft.config,
        hasManualQuestionOverrides: _hasManualQuestionOverrides,
        questions: _questions,
      );
      setState(() => _didChange = true);
      await AchievementService.instance.recordQuizSetRegenerated();
      if (mounted) {
        unawaited(
          AchievementUnlockFeedbackService.checkAndNotify(
            context,
            trigger: 'quiz_set_regenerated',
          ),
        );
      }

      _showEditorMessage(
        refreshHadError
            ? 'Quiz set regenerated. Reopen this screen if the latest questions are not visible yet.'
            : 'Quiz set updated and regenerated.',
      );
      return true;
    } on StateError catch (error) {
      _showEditorMessage(
        QuizGenerationFeedbackService.messageForError(error),
        isError: true,
      );
      return false;
    } catch (error, stackTrace) {
      await _logUnexpectedEditorFailure(
        stage: 'regenerate_quiz_set',
        error: error,
        stackTrace: stackTrace,
      );
      _showEditorMessage(
        QuizGenerationFeedbackService.messageForUnexpectedError(error),
        isError: true,
      );
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _saveAndRegenerateInProgress = false;
          _regeneratingSet = false;
        });
      } else {
        _saveAndRegenerateInProgress = false;
        _regeneratingSet = false;
      }
    }
  }

  Widget _buildEditorActionButton({
    required BuildContext context,
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
    bool loading = false,
  }) {
    final theme = Theme.of(context);
    return SizedBox(
      height: _actionButtonHeight,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_actionButtonRadius),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          textStyle: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (loading)
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    theme.colorScheme.onPrimary,
                  ),
                ),
              )
            else
              Icon(icon, size: 20),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditorActionButtons(BuildContext context) {
    final disabled = _saveAndRegenerateBusy;
    final regenerateDisabled = !_canSaveAndRegenerate;
    final addQuizButton = _buildEditorActionButton(
      context: context,
      onPressed: disabled ? null : _startAddQuizFlow,
      icon: Icons.add_circle_outline_rounded,
      label: 'Add Quiz',
    );
    final regenerateButton = _buildEditorActionButton(
      context: context,
      onPressed: regenerateDisabled ? null : _regenerateQuizSet,
      icon: Icons.refresh_rounded,
      label: _regeneratingSet
          ? 'Regenerating...'
          : _saveAndRegenerateBusy
          ? 'Saving changes...'
          : 'Save Changes and Regenerate',
      loading: _saveAndRegenerateBusy,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              addQuizButton,
              const SizedBox(height: 10),
              regenerateButton,
            ],
          );
        }

        return Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Row(
              children: [
                Expanded(child: addQuizButton),
                const SizedBox(width: 10),
                Expanded(child: regenerateButton),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<int?> _resolveQuizSetNoteId() async {
    if (_questions.isNotEmpty && _questions.first.noteId > 0) {
      return _questions.first.noteId;
    }

    final normalizedFileName = _currentFile.fileName.trim().toLowerCase();
    final notes = await _db.getNotes();
    if (notes.isNotEmpty) {
      final matched = notes
          .where((note) => note.id != null)
          .firstWhere(
            (note) => note.title.trim().toLowerCase() == normalizedFileName,
            orElse: () => notes.first,
          );
      if (matched.id != null && matched.id! > 0) {
        return matched.id;
      }
    }

    final insertedId = await _db.insertNote(
      NoteModel(
        title: _currentFile.fileName,
        content: _currentFile.extractedText,
        sourceType: 'manual',
        createdAt: DateTime.now(),
      ),
    );
    return insertedId > 0 ? insertedId : null;
  }

  QuestionModel _buildQuestionTemplateForType({
    required QuizType type,
    required int noteId,
  }) {
    final sourceFile = _currentFile.fileName;

    switch (type) {
      case QuizType.trueFalse:
        return QuestionModel(
          noteId: noteId,
          question: 'New true or false statement.',
          options: const ['True', 'False'],
          correctIndex: 0,
          difficulty: _difficulty,
          sourceFile: sourceFile,
          questionTypeId: type.id,
          answerPayload: const {'response_mode': 'true_false'},
        );
      case QuizType.identification:
        return QuestionModel(
          noteId: noteId,
          question: 'Identify the correct term.',
          options: const ['Term A', 'Term B', 'Term C', 'Term D'],
          correctIndex: 0,
          difficulty: _difficulty,
          sourceFile: sourceFile,
          questionTypeId: type.id,
        );
      case QuizType.multipleChoice:
        return QuestionModel(
          noteId: noteId,
          question: 'New multiple choice question.',
          options: const ['Option A', 'Option B', 'Option C', 'Option D'],
          correctIndex: 0,
          difficulty: _difficulty,
          sourceFile: sourceFile,
          questionTypeId: type.id,
        );
      case QuizType.fillInTheBlanks:
        return QuestionModel(
          noteId: noteId,
          question: 'Fill in the blank: _____',
          options: const ['Sample answer'],
          correctIndex: 0,
          difficulty: _difficulty,
          sourceFile: sourceFile,
          questionTypeId: type.id,
          answerPayload: const {
            'response_mode': 'typed_blank',
            'acceptable_answers': ['Sample answer'],
          },
        );
      case QuizType.flashcard:
        const front = 'New concept';
        const back = 'Definition for the new concept.';
        return QuestionModel(
          noteId: noteId,
          question: 'Flashcard: $front',
          options: _buildFlashcardSupportOptions(front, back),
          correctIndex: 0,
          difficulty: _difficulty,
          sourceFile: sourceFile,
          questionTypeId: type.id,
          answerPayload: const {
            'flashcard_front': front,
            'flashcard_back': back,
          },
        );
      case QuizType.matching:
        final pairs = <Map<String, String>>[
          {'left': 'Term 1', 'right': 'Definition 1'},
          {'left': 'Term 2', 'right': 'Definition 2'},
          {'left': 'Term 3', 'right': 'Definition 3'},
        ];
        return QuestionModel(
          noteId: noteId,
          question: 'Match each term with its definition.',
          options: _matchingOptionsFromPairs(pairs),
          correctIndex: 0,
          difficulty: _difficulty,
          sourceFile: sourceFile,
          questionTypeId: type.id,
          answerPayload: {
            'matching_mode': 'pair_match',
            'matching_pairs': pairs,
            'left_items': pairs
                .map((pair) => pair['left'])
                .toList(growable: false),
            'right_items': pairs
                .map((pair) => pair['right'])
                .toList(growable: false),
          },
        );
      case QuizType.multipleResponse:
        return QuestionModel(
          noteId: noteId,
          question: 'Select all correct statements.',
          options: const [
            'Statement A',
            'Statement B',
            'Statement C',
            'Statement D',
          ],
          correctIndex: 0,
          difficulty: _difficulty,
          sourceFile: sourceFile,
          questionTypeId: type.id,
          answerPayload: const {
            'correct_indices': [0, 1],
          },
        );
      case QuizType.evaluation:
        const reference = 'Sample reference answer.';
        return QuestionModel(
          noteId: noteId,
          question: 'Explain the concept in your own words.',
          options: const [reference],
          correctIndex: 0,
          difficulty: _difficulty,
          sourceFile: sourceFile,
          questionTypeId: type.id,
          answerPayload: {
            'response_mode': 'long_text',
            'reference_answer': reference,
            'expected_keywords': _keywordsFromReference(reference),
          },
        );
    }
  }

  IconData _iconForQuizType(QuizType type) {
    switch (type) {
      case QuizType.trueFalse:
        return Icons.toggle_on_rounded;
      case QuizType.identification:
        return Icons.badge_rounded;
      case QuizType.multipleChoice:
        return Icons.radio_button_checked_rounded;
      case QuizType.fillInTheBlanks:
        return Icons.edit_note_rounded;
      case QuizType.matching:
        return Icons.link_rounded;
      case QuizType.flashcard:
        return Icons.style_rounded;
      case QuizType.evaluation:
        return Icons.rate_review_rounded;
      case QuizType.multipleResponse:
        return Icons.checklist_rounded;
    }
  }

  Future<QuizType?> _pickQuizTypeForAddQuiz() async {
    return showDialog<QuizType>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Add Quiz'),
          content: SizedBox(
            width: 360,
            child: ListView(
              shrinkWrap: true,
              children: studyQuizTypes()
                  .map(
                    (type) => ListTile(
                      leading: Icon(_iconForQuizType(type)),
                      title: Text(type.label),
                      onTap: () => Navigator.of(dialogContext).pop(type),
                    ),
                  )
                  .toList(growable: false),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _startAddQuizFlow() async {
    final selectedType = await _pickQuizTypeForAddQuiz();
    if (selectedType == null) {
      return;
    }

    final noteId = await _resolveQuizSetNoteId();
    if (noteId == null || noteId <= 0) {
      _showEditorMessage(
        'Unable to prepare a new quiz right now. Please try again.',
        isError: true,
      );
      return;
    }

    final template = _buildQuestionTemplateForType(
      type: selectedType,
      noteId: noteId,
    );
    await _openEditQuestionDialog(template, isNew: true);
  }

  Future<void> _deleteQuizQuestion(QuestionModel question) async {
    if (question.id == null) {
      _showEditorMessage(
        'This quiz could not be deleted because it has no saved id.',
        isError: true,
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete Quiz'),
          content: const Text('Delete this quiz from the current quiz set?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete Quiz'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    try {
      final deleted = await _db.deleteQuestionById(
        question.id!,
        sourceFile: _currentFile.fileName,
      );
      if (!deleted) {
        _showEditorMessage(
          'Unable to delete this quiz right now. Please try again.',
          isError: true,
        );
        return;
      }

      if (!mounted) {
        return;
      }
      await _loadQuestions();
      await _persistQuestionSetAsCanonicalSource();
      _markDirty();
      _showEditorMessage('Quiz deleted from this set.');
    } catch (_) {
      _showEditorMessage(
        'Unable to delete this quiz right now. Please try again.',
        isError: true,
      );
    }
  }

  void _showEditorMessage(String message, {bool isError = false}) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  Future<bool> _runEditorFollowUpSteps({
    required String stagePrefix,
    required Map<String, Future<void> Function()> steps,
  }) async {
    var hadError = false;
    await QuizGenerationFollowUpService.runSteps(
      steps: steps,
      onStepError: (step, error, stackTrace) async {
        hadError = true;
        await _logUnexpectedEditorFailure(
          stage: '${stagePrefix}_$step',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );
    return hadError;
  }

  String _quizSetSaveFailureMessageForError(Object error) {
    final normalized = QuizGenerationFeedbackService.debugSummaryForError(
      error,
    ).toLowerCase();
    if (normalized.contains('database') ||
        normalized.contains('sqlite') ||
        normalized.contains('platformexception') ||
        normalized.contains('channel')) {
      return "We couldn't finish saving this quiz set right now. Please try again.";
    }
    if (normalized.contains('setstate') || normalized.contains('mounted')) {
      return 'This quiz set was saved, but the screen could not finish refreshing. Reopen it to continue.';
    }
    return "We couldn't update this quiz set right now. Please try again.";
  }

  Future<void> _logUnexpectedEditorFailure({
    required String stage,
    required Object error,
    required StackTrace stackTrace,
  }) async {
    await OperationalEventService.logEvent(
      'quiz_set_editor_unexpected_failure',
      fields: {
        'stage': stage,
        'error_type': error.runtimeType.toString(),
        'message': QuizGenerationFeedbackService.debugSummaryForError(error),
        'stack_head': stackTrace.toString().split('\n').first,
      },
    );
  }

  List<QuestionModel> get _visibleQuestions {
    final query = _searchController.text.trim().toLowerCase();
    final filtered = _selectedType == null
        ? List<QuestionModel>.from(_questions)
        : _questions
              .where((q) => matchesQuizType(q, _selectedType!))
              .toList(growable: false);

    final searched = query.isEmpty
        ? filtered
        : filtered
              .where((q) {
                final haystack =
                    '${q.question} ${q.options.join(' ')} ${inferQuizType(q).label}'
                        .toLowerCase();
                return haystack.contains(query);
              })
              .toList(growable: false);

    searched.sort((a, b) {
      switch (_sortMode) {
        case _QuestionSortMode.quizType:
          final typeCompare = inferQuizType(
            a,
          ).label.compareTo(inferQuizType(b).label);
          if (typeCompare != 0) {
            return typeCompare;
          }
          return a.question.toLowerCase().compareTo(b.question.toLowerCase());
        case _QuestionSortMode.questionAZ:
          return a.question.toLowerCase().compareTo(b.question.toLowerCase());
      }
    });

    return searched;
  }

  Map<QuizType, int> get _questionTypeCounts {
    final counts = <QuizType, int>{};
    for (final q in _questions) {
      final type = inferQuizType(q);
      counts[type] = (counts[type] ?? 0) + 1;
    }
    return counts;
  }

  List<String> _buildFlashcardSupportOptions(String front, String back) {
    return <String>[
      back,
      'Study the exact note linked to $front.',
      'Recall the source wording before flipping.',
      'Review this concept again if unsure.',
    ];
  }

  List<String> _normalizedOptions(List<String> options) {
    final normalized = List<String>.from(options, growable: true);
    while (normalized.length < 4) {
      normalized.add('');
    }
    return normalized.take(4).toList(growable: false);
  }

  List<String> _matchingOptionsFromPairs(List<Map<String, String>> pairs) {
    final rightItems = <String>[];
    for (final pair in pairs) {
      final right = (pair['right'] ?? '').trim();
      if (right.isNotEmpty && !rightItems.contains(right)) {
        rightItems.add(right);
      }
    }
    return _normalizedOptions(rightItems);
  }

  List<String> _keywordsFromReference(String input) {
    const stopWords = <String>{
      'about',
      'after',
      'again',
      'also',
      'and',
      'are',
      'because',
      'from',
      'have',
      'into',
      'that',
      'their',
      'there',
      'these',
      'this',
      'under',
      'what',
      'when',
      'which',
      'with',
      'your',
    };
    return input
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .map((value) => value.trim())
        .where((value) => value.length >= 4 && !stopWords.contains(value))
        .toSet()
        .take(6)
        .toList(growable: false);
  }

  Widget _buildScoreSummaryCard(BuildContext context) {
    final theme = Theme.of(context);
    final scoredTypes = studyQuizTypes()
        .where((type) => _scoreSummary.scoreForType(type).attempted > 0)
        .toList(growable: false);
    final accuracyPercent = _scoreSummary.attempted <= 0
        ? 0
        : _scoreSummary.accuracyPercent.round();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Score summary', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'Review the total score and the per-type breakdown for this source file.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(label: Text('Total score: $accuracyPercent%')),
                Chip(label: Text('Correct: ${_scoreSummary.correct}')),
                Chip(label: Text('Wrong: ${_scoreSummary.wrong}')),
                Chip(label: Text('Attempts: ${_scoreSummary.attempted}')),
              ],
            ),
            const SizedBox(height: 12),
            if (scoredTypes.isEmpty)
              Text(
                'No locked-app quiz answers have been recorded for this source file yet.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              ...scoredTypes.map((type) {
                final summary = _scoreSummary.scoreForType(type);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          type.label,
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
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Future<void> _openEditQuestionDialog(
    QuestionModel question, {
    bool isNew = false,
  }) async {
    final quizType = inferQuizType(question);
    final questionController = TextEditingController(text: question.question);
    final optionAController = TextEditingController(text: question.options[0]);
    final optionBController = TextEditingController(text: question.options[1]);
    final optionCController = TextEditingController(text: question.options[2]);
    final optionDController = TextEditingController(text: question.options[3]);
    final flashcardFrontController = TextEditingController(
      text: question.flashcardFront ?? '',
    );
    final flashcardBackController = TextEditingController(
      text: question.flashcardBack ?? '',
    );
    final typedAnswersController = TextEditingController(
      text: question.acceptableAnswers.join(', '),
    );
    final evaluationReferenceController = TextEditingController(
      text: question.evaluationReferenceAnswer ?? '',
    );
    final matchingLeftControllers = <TextEditingController>[];
    final matchingRightControllers = <TextEditingController>[];
    final seededPairs = question.matchingPairs.isNotEmpty
        ? question.matchingPairs
        : List.generate(
            3,
            (index) => <String, String>{
              'left': index < question.matchingLeftItems.length
                  ? question.matchingLeftItems[index]
                  : '',
              'right': index < question.matchingRightItems.length
                  ? question.matchingRightItems[index]
                  : '',
            },
          );
    for (final pair in seededPairs.where(
      (pair) =>
          (pair['left'] ?? '').trim().isNotEmpty ||
          (pair['right'] ?? '').trim().isNotEmpty,
    )) {
      matchingLeftControllers.add(
        TextEditingController(text: (pair['left'] ?? '').trim()),
      );
      matchingRightControllers.add(
        TextEditingController(text: (pair['right'] ?? '').trim()),
      );
    }
    while (matchingLeftControllers.length < 3) {
      matchingLeftControllers.add(TextEditingController());
      matchingRightControllers.add(TextEditingController());
    }

    var correctIndex = question.correctIndex.clamp(0, 3);
    final selectedMultipleResponseIndices = question.correctIndices.toSet();
    var dialogSaving = false;
    var shouldRegenerateAfterSave = false;

    Future<void> save(
      StateSetter setDialogState,
      BuildContext dialogContext, {
      required bool regenerateAfterSave,
    }) async {
      if (dialogSaving) {
        return;
      }

      String nextQuestion = questionController.text.trim();
      List<String> nextOptions = [
        optionAController.text.trim(),
        optionBController.text.trim(),
        optionCController.text.trim(),
        optionDController.text.trim(),
      ];
      var nextCorrectIndex = correctIndex;
      Map<String, Object?>? nextAnswerPayload = question.answerPayload == null
          ? null
          : Map<String, Object?>.from(question.answerPayload!);

      if (quizType == QuizType.flashcard) {
        final nextFront = flashcardFrontController.text.trim();
        final nextBack = flashcardBackController.text.trim();
        if (nextFront.isEmpty || nextBack.isEmpty) {
          _showEditorMessage(
            'Fill both flashcard front and back.',
            isError: true,
          );
          return;
        }
        nextQuestion = 'Flashcard: $nextFront';
        nextOptions = _buildFlashcardSupportOptions(nextFront, nextBack);
        nextCorrectIndex = 0;
        nextAnswerPayload = <String, Object?>{
          ...?nextAnswerPayload,
          'flashcard_front': nextFront,
          'flashcard_back': nextBack,
        };
      } else if (quizType == QuizType.trueFalse) {
        if (nextQuestion.isEmpty) {
          _showEditorMessage('Enter the question text.', isError: true);
          return;
        }
        nextOptions = _normalizedOptions(const ['True', 'False']);
        nextCorrectIndex = correctIndex.clamp(0, 1);
        nextAnswerPayload = <String, Object?>{
          ...?nextAnswerPayload,
          'response_mode': 'true_false',
        };
      } else if (quizType == QuizType.fillInTheBlanks) {
        final acceptableAnswers = typedAnswersController.text
            .split(',')
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList(growable: false);
        if (nextQuestion.isEmpty || acceptableAnswers.isEmpty) {
          _showEditorMessage(
            'Enter the prompt and at least one answer.',
            isError: true,
          );
          return;
        }
        nextOptions = _normalizedOptions([acceptableAnswers.first]);
        nextCorrectIndex = 0;
        nextAnswerPayload = <String, Object?>{
          ...?nextAnswerPayload,
          'response_mode': 'typed_blank',
          'acceptable_answers': acceptableAnswers,
        };
      } else if (quizType == QuizType.evaluation) {
        final referenceAnswer = evaluationReferenceController.text.trim();
        if (nextQuestion.isEmpty || referenceAnswer.isEmpty) {
          _showEditorMessage(
            'Enter the prompt and the reference answer.',
            isError: true,
          );
          return;
        }
        nextOptions = _normalizedOptions([referenceAnswer]);
        nextCorrectIndex = 0;
        nextAnswerPayload = <String, Object?>{
          ...?nextAnswerPayload,
          'response_mode': 'long_text',
          'reference_answer': referenceAnswer,
          'expected_keywords': _keywordsFromReference(referenceAnswer),
        };
      } else if (quizType == QuizType.matching) {
        final pairs = <Map<String, String>>[];
        for (var i = 0; i < matchingLeftControllers.length; i++) {
          final left = matchingLeftControllers[i].text.trim();
          final right = matchingRightControllers[i].text.trim();
          if (left.isEmpty && right.isEmpty) {
            continue;
          }
          if (left.isEmpty || right.isEmpty) {
            _showEditorMessage(
              'Fill both sides of every matching pair.',
              isError: true,
            );
            return;
          }
          pairs.add(<String, String>{'left': left, 'right': right});
        }
        if (nextQuestion.isEmpty || pairs.length < 3) {
          _showEditorMessage(
            'Add at least three complete matching pairs.',
            isError: true,
          );
          return;
        }
        nextOptions = _matchingOptionsFromPairs(pairs);
        nextCorrectIndex = 0;
        nextAnswerPayload = <String, Object?>{
          ...?nextAnswerPayload,
          'matching_mode': 'pair_match',
          'matching_pairs': pairs,
          'left_items': pairs
              .map((pair) => pair['left'])
              .toList(growable: false),
          'right_items': pairs
              .map((pair) => pair['right'])
              .toList(growable: false),
        };
      } else {
        if (nextQuestion.isEmpty ||
            nextOptions.any((option) => option.isEmpty)) {
          _showEditorMessage(
            'Fill all question and option fields.',
            isError: true,
          );
          return;
        }

        if (quizType == QuizType.multipleResponse) {
          final normalized = selectedMultipleResponseIndices.toList(
            growable: false,
          )..sort();
          if (normalized.length < 2) {
            _showEditorMessage(
              'Select at least two correct answers.',
              isError: true,
            );
            return;
          }
          nextCorrectIndex = normalized.first;
          nextAnswerPayload = <String, Object?>{
            ...?nextAnswerPayload,
            'correct_indices': normalized,
          };
        }
      }

      setDialogState(() => dialogSaving = true);

      bool updated = false;
      try {
        final nextQuestionModel = QuestionModel(
          id: isNew ? null : question.id,
          noteId: question.noteId,
          question: nextQuestion,
          options: nextOptions,
          correctIndex: nextCorrectIndex,
          difficulty: question.difficulty,
          sourceFile: _currentFile.fileName,
          traceability: question.traceability,
          questionTypeId: (question.questionTypeId ?? quizType.id),
          answerPayload: nextAnswerPayload,
        );

        final questionChanged =
            isNew ||
            question.id == null ||
            _questionSnapshotKey(nextQuestionModel) !=
                _questionSnapshotKey(question);
        if (!questionChanged) {
          if (dialogContext.mounted) {
            Navigator.of(dialogContext).pop(false);
          }
          return;
        }

        if (isNew || question.id == null) {
          await _db.insertQuestions([nextQuestionModel]);
          updated = true;
        } else {
          updated = await _db.updateQuestion(nextQuestionModel);
        }
      } catch (_) {
        if (dialogContext.mounted) {
          setDialogState(() => dialogSaving = false);
        }
        _showEditorMessage(
          'Something went wrong while saving your quiz. Please try again.',
          isError: true,
        );
        return;
      }

      if (!mounted) {
        return;
      }

      if (!updated) {
        if (dialogContext.mounted) {
          setDialogState(() => dialogSaving = false);
        }
        _showEditorMessage(
          'Something went wrong while saving your quiz. Please try again.',
          isError: true,
        );
        return;
      }

      shouldRegenerateAfterSave = regenerateAfterSave;
      if (dialogContext.mounted) {
        Navigator.of(dialogContext).pop(true);
      }
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(isNew ? 'Add Quiz' : 'Edit question'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (quizType != QuizType.flashcard) ...[
                      TextField(
                        controller: questionController,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Question text',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ] else ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Flashcards use a front and back instead of a normal question.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (quizType == QuizType.flashcard) ...[
                      TextField(
                        controller: flashcardFrontController,
                        decoration: const InputDecoration(
                          labelText: 'Flashcard front',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: flashcardBackController,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          labelText: 'Flashcard back',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ] else if (quizType == QuizType.fillInTheBlanks) ...[
                      TextField(
                        controller: typedAnswersController,
                        decoration: const InputDecoration(
                          labelText: 'Accepted answers (comma-separated)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ] else if (quizType == QuizType.evaluation) ...[
                      TextField(
                        controller: evaluationReferenceController,
                        maxLines: 5,
                        decoration: const InputDecoration(
                          labelText: 'Reference answer',
                          border: OutlineInputBorder(),
                          alignLabelWithHint: true,
                        ),
                      ),
                    ] else if (quizType == QuizType.matching) ...[
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Edit each matching pair below.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ...List.generate(matchingLeftControllers.length, (index) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: matchingLeftControllers[index],
                                  decoration: InputDecoration(
                                    labelText: 'Left ${index + 1}',
                                    border: const OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: matchingRightControllers[index],
                                  decoration: InputDecoration(
                                    labelText: 'Right ${index + 1}',
                                    border: const OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () {
                            setDialogState(() {
                              matchingLeftControllers.add(
                                TextEditingController(),
                              );
                              matchingRightControllers.add(
                                TextEditingController(),
                              );
                            });
                          },
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Add pair'),
                        ),
                      ),
                    ] else if (quizType == QuizType.trueFalse) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'True/False uses fixed choices only.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ] else ...[
                      TextField(
                        controller: optionAController,
                        decoration: const InputDecoration(
                          labelText: 'Option A',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: optionBController,
                        decoration: const InputDecoration(
                          labelText: 'Option B',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: optionCController,
                        decoration: const InputDecoration(
                          labelText: 'Option C',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: optionDController,
                        decoration: const InputDecoration(
                          labelText: 'Option D',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    if (quizType == QuizType.multipleResponse)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Correct answers',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          const SizedBox(height: 8),
                          ...List.generate(4, (index) {
                            return CheckboxListTile(
                              value: selectedMultipleResponseIndices.contains(
                                index,
                              ),
                              title: Text(
                                'Option ${String.fromCharCode(65 + index)}',
                              ),
                              contentPadding: EdgeInsets.zero,
                              onChanged: (value) {
                                setDialogState(() {
                                  if (value == true) {
                                    selectedMultipleResponseIndices.add(index);
                                  } else {
                                    selectedMultipleResponseIndices.remove(
                                      index,
                                    );
                                  }
                                });
                              },
                            );
                          }),
                        ],
                      )
                    else if (quizType == QuizType.trueFalse)
                      DropdownButtonFormField<int>(
                        initialValue: correctIndex.clamp(0, 1),
                        items: const [
                          DropdownMenuItem(
                            value: 0,
                            child: Text('Correct: True'),
                          ),
                          DropdownMenuItem(
                            value: 1,
                            child: Text('Correct: False'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) {
                            return;
                          }
                          setDialogState(() => correctIndex = value);
                        },
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                        ),
                      )
                    else if (quizType == QuizType.multipleChoice ||
                        quizType == QuizType.identification)
                      DropdownButtonFormField<int>(
                        initialValue: correctIndex,
                        items: const [
                          DropdownMenuItem(value: 0, child: Text('Correct: A')),
                          DropdownMenuItem(value: 1, child: Text('Correct: B')),
                          DropdownMenuItem(value: 2, child: Text('Correct: C')),
                          DropdownMenuItem(value: 3, child: Text('Correct: D')),
                        ],
                        onChanged: (value) {
                          if (value == null) {
                            return;
                          }
                          setDialogState(() => correctIndex = value);
                        },
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                        ),
                      ),
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        'Difficulty stays ${_configService.difficultyLabel(question.difficulty)} for this quiz set.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: dialogSaving
                      ? null
                      : () => save(
                          setDialogState,
                          dialogContext,
                          regenerateAfterSave: false,
                        ),
                  child: Text(dialogSaving ? 'Saving...' : 'Save'),
                ),
              ],
            );
          },
        );
      },
    );

    await WidgetsBinding.instance.endOfFrame;

    questionController.dispose();
    optionAController.dispose();
    optionBController.dispose();
    optionCController.dispose();
    optionDController.dispose();
    flashcardFrontController.dispose();
    flashcardBackController.dispose();
    typedAnswersController.dispose();
    evaluationReferenceController.dispose();
    for (final controller in matchingLeftControllers) {
      controller.dispose();
    }
    for (final controller in matchingRightControllers) {
      controller.dispose();
    }

    if (saved == true) {
      await _loadQuestions();
      await _persistQuestionSetAsCanonicalSource();
      _markDirty();
      if (shouldRegenerateAfterSave && mounted) {
        await _regenerateQuizSet();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleQuestions = _visibleQuestions;
    final typeCounts = _questionTypeCounts;

    return PopScope<bool>(
      canPop: _allowImmediatePop,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) {
          return;
        }
        if (_allowImmediatePop && mounted) {
          setState(() => _allowImmediatePop = false);
          return;
        }
        await _handleBackButtonPressed();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            onPressed: _handleBackButtonPressed,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          title: const Text('Quiz Set Manager'),
        ),
        body: SafeArea(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final horizontal = constraints.maxWidth >= 980
                        ? 28.0
                        : 16.0;
                    return RefreshIndicator(
                      onRefresh: _loadQuestions,
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(
                          horizontal,
                          16,
                          horizontal,
                          16,
                        ),
                        children: [
                          Form(
                            key: _formKey,
                            autovalidateMode: _showValidationErrors
                                ? AutovalidateMode.always
                                : AutovalidateMode.disabled,
                            child: Card(
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      'Quiz set information',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                    ),
                                    const SizedBox(height: 10),
                                    TextFormField(
                                      controller: _fileNameController,
                                      onChanged: (_) => _markDirty(),
                                      decoration: const InputDecoration(
                                        labelText: 'Quiz set name',
                                        border: OutlineInputBorder(),
                                      ),
                                      validator: (value) {
                                        if (value == null ||
                                            value.trim().isEmpty) {
                                          return 'Enter a quiz set name.';
                                        }
                                        return null;
                                      },
                                    ),
                                    const SizedBox(height: 10),
                                    TextFormField(
                                      controller: _fileTypeController,
                                      onChanged: (_) => _markDirty(),
                                      decoration: const InputDecoration(
                                        labelText: 'File type',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    TextFormField(
                                      controller: _extractedTextController,
                                      onChanged: (_) => _markDirty(),
                                      maxLines: 6,
                                      decoration: const InputDecoration(
                                        labelText: 'Extracted source text',
                                        border: OutlineInputBorder(),
                                        alignLabelWithHint: true,
                                      ),
                                      validator: (value) {
                                        if (value == null ||
                                            value.trim().isEmpty) {
                                          return 'Enter extracted source text.';
                                        }
                                        return null;
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          _buildScoreSummaryCard(context),
                          const SizedBox(height: 14),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Generation settings',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Update quiz types for this source file.',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    'Quiz types',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelLarge,
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: studyQuizTypes()
                                        .map((type) {
                                          final currentCount =
                                              typeCounts[type] ?? 0;
                                          return FilterChip(
                                            label: Text(
                                              currentCount > 0
                                                  ? '${type.label} ($currentCount)'
                                                  : type.label,
                                            ),
                                            selected: _enabledQuizTypes
                                                .contains(type),
                                            onSelected: (selected) =>
                                                _toggleQuizType(type, selected),
                                          );
                                        })
                                        .toList(growable: false),
                                  ),
                                  const SizedBox(height: 14),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: Text(
                                      'Regeneration uses the same source file text and replaces the current question set for this file.',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  _buildEditorActionButtons(context),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Questions in this quiz set (${_questions.length})',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'Review generated questions and sort them by type.',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: _searchController,
                                    onChanged: (_) => setState(() {}),
                                    decoration: const InputDecoration(
                                      labelText:
                                          'Search questions, options, or type',
                                      prefixIcon: Icon(Icons.search_rounded),
                                      border: OutlineInputBorder(),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      FilterChip(
                                        label: const Text('All'),
                                        selected: _selectedType == null,
                                        onSelected: (_) {
                                          setState(() => _selectedType = null);
                                        },
                                      ),
                                      ...studyQuizTypes().map((type) {
                                        final count = typeCounts[type] ?? 0;
                                        return FilterChip(
                                          label: Text('${type.label}: $count'),
                                          selected: _selectedType == type,
                                          onSelected: (selected) {
                                            setState(
                                              () => _selectedType = selected
                                                  ? type
                                                  : null,
                                            );
                                          },
                                        );
                                      }),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  DropdownButtonFormField<_QuestionSortMode>(
                                    initialValue: _sortMode,
                                    decoration: const InputDecoration(
                                      labelText: 'Sort questions by',
                                      border: OutlineInputBorder(),
                                    ),
                                    items: const [
                                      DropdownMenuItem(
                                        value: _QuestionSortMode.quizType,
                                        child: Text('Quiz type (A-Z)'),
                                      ),
                                      DropdownMenuItem(
                                        value: _QuestionSortMode.questionAZ,
                                        child: Text('Question text (A-Z)'),
                                      ),
                                    ],
                                    onChanged: (value) {
                                      if (value == null) {
                                        return;
                                      }
                                      setState(() => _sortMode = value);
                                    },
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'Showing ${visibleQuestions.length} question(s)',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (visibleQuestions.isEmpty)
                            const Card(
                              child: Padding(
                                padding: EdgeInsets.all(16),
                                child: Text(
                                  'No questions found for the selected type.',
                                ),
                              ),
                            )
                          else
                            ...visibleQuestions.map((q) {
                              final type = inferQuizType(q);
                              final labels = ['A', 'B', 'C', 'D'];
                              final safeCorrectIndex =
                                  q.correctIndex >= 0 &&
                                      q.correctIndex < q.options.length
                                  ? q.correctIndex
                                  : 0;
                              final correctAnswer = q.options[safeCorrectIndex];
                              return Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              type.label,
                                              style: Theme.of(
                                                context,
                                              ).textTheme.labelLarge,
                                            ),
                                          ),
                                          Semantics(
                                            button: true,
                                            label: 'Edit question',
                                            child: TextButton.icon(
                                              onPressed: () =>
                                                  _openEditQuestionDialog(q),
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                              ),
                                              label: const Text('Edit'),
                                            ),
                                          ),
                                          Semantics(
                                            button: true,
                                            label: 'Delete quiz',
                                            child: TextButton.icon(
                                              onPressed: () =>
                                                  _deleteQuizQuestion(q),
                                              icon: const Icon(
                                                Icons.delete_outline_rounded,
                                              ),
                                              label: const Text('Delete Quiz'),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(q.question),
                                      const SizedBox(height: 8),
                                      ...List.generate(q.options.length, (
                                        index,
                                      ) {
                                        final correct =
                                            index == safeCorrectIndex;
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 4,
                                          ),
                                          child: Text(
                                            '${labels[index]}. ${q.options[index]}${correct ? '  ✓' : ''}',
                                            style: TextStyle(
                                              fontWeight: correct
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                            ),
                                          ),
                                        );
                                      }),
                                      const SizedBox(height: 8),
                                      Text(
                                        'Correct answer: ${labels[safeCorrectIndex]}. $correctAnswer',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}
