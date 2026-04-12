import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/study_file_integrity_service.dart';

class DatabaseHelper {
  DatabaseHelper._();

  static final DatabaseHelper instance = DatabaseHelper._();
  static const MethodChannel _channel = MethodChannel('lockin/native');
  static final bool _enableRuntimeCaches = kReleaseMode || kProfileMode;
  final ValueNotifier<int> _quizSetCatalogRevision = ValueNotifier<int>(0);

  List<NoteModel>? _notesCache;
  Future<List<NoteModel>>? _notesInFlight;
  List<StudyFileModel>? _studyFilesCache;
  Future<List<StudyFileModel>>? _studyFilesInFlight;
  List<LockedAppModel>? _lockedAppsCache;
  Future<List<LockedAppModel>>? _lockedAppsInFlight;
  final Map<String, List<QuestionModel>> _questionsBySourceCache =
      <String, List<QuestionModel>>{};
  final Map<String, Future<List<QuestionModel>>> _questionsBySourceInFlight =
      <String, Future<List<QuestionModel>>>{};

  ValueListenable<int> get quizSetCatalogRevisionListenable =>
      _quizSetCatalogRevision;

  String _normalizedSourceFileKey(String sourceFile) =>
      sourceFile.trim().toLowerCase();

  bool get _cachingEnabled => _enableRuntimeCaches;

  List<T> _copyList<T>(List<T> items) => List<T>.from(items, growable: false);

  void _invalidateNotesCache() {
    _notesCache = null;
    _notesInFlight = null;
  }

  void _invalidateStudyFileCache() {
    _studyFilesCache = null;
    _studyFilesInFlight = null;
  }

  void _invalidateLockedAppsCache() {
    _lockedAppsCache = null;
    _lockedAppsInFlight = null;
  }

  void _invalidateQuestionCaches({String? sourceFile, String? oldSourceFile}) {
    final keys = <String>{
      if ((sourceFile ?? '').trim().isNotEmpty)
        _normalizedSourceFileKey(sourceFile!),
      if ((oldSourceFile ?? '').trim().isNotEmpty)
        _normalizedSourceFileKey(oldSourceFile!),
    };
    if (keys.isEmpty) {
      _questionsBySourceCache.clear();
      _questionsBySourceInFlight.clear();
      return;
    }
    for (final key in keys) {
      _questionsBySourceCache.remove(key);
      _questionsBySourceInFlight.remove(key);
    }
  }

  void _notifyQuizSetCatalogChanged() {
    _quizSetCatalogRevision.value += 1;
  }

  Future<int> insertNote(NoteModel note) async {
    final id = await _channel.invokeMethod<int>('insertNote', {
      'note': note.toMap(),
    });
    _invalidateNotesCache();
    return id ?? 0;
  }

  Future<List<NoteModel>> getNotes() async {
    if (!_cachingEnabled) {
      final raw = await _channel.invokeMethod<dynamic>('getNotes');
      return (raw as List<dynamic>? ?? <dynamic>[])
          .map((e) => Map<String, Object?>.from(e as Map))
          .map(NoteModel.fromMap)
          .toList(growable: false);
    }
    final cached = _notesCache;
    if (cached != null) {
      return _copyList(cached);
    }
    final inFlight = _notesInFlight;
    if (inFlight != null) {
      return _copyList(await inFlight);
    }
    final future = () async {
      final raw = await _channel.invokeMethod<dynamic>('getNotes');
      final list = (raw as List<dynamic>? ?? <dynamic>[])
          .map((e) => Map<String, Object?>.from(e as Map))
          .map(NoteModel.fromMap)
          .toList(growable: false);
      _notesCache = list;
      return list;
    }();
    _notesInFlight = future;
    try {
      return _copyList(await future);
    } finally {
      _notesInFlight = null;
    }
  }

  Future<void> deleteNote(int id) async {
    await _channel.invokeMethod<void>('deleteNote', {'id': id});
    _invalidateNotesCache();
  }

  Future<bool> updateNote(NoteModel note) async {
    final raw = await _channel.invokeMethod<dynamic>('updateNote', {
      'note': note.toMap(),
    });
    if (raw == true) {
      _invalidateNotesCache();
    }
    return raw == true;
  }

  Future<void> insertQuestions(List<QuestionModel> questions) async {
    await _channel.invokeMethod<void>('insertQuestions', {
      'questions': questions.map((e) => e.toMap()).toList(),
    });
    final affectedSources = questions
        .map((question) => question.sourceFile ?? '')
        .where((value) => value.trim().isNotEmpty)
        .toSet();
    if (affectedSources.isEmpty) {
      _invalidateQuestionCaches();
      _notifyQuizSetCatalogChanged();
      return;
    }
    for (final source in affectedSources) {
      _invalidateQuestionCaches(sourceFile: source);
    }
    _notifyQuizSetCatalogChanged();
  }

  Future<List<QuestionModel>> getQuestions({
    int? noteId,
    String? difficulty,
    String? sourceFile,
  }) async {
    final raw = await _channel.invokeMethod<dynamic>('getQuestions', {
      'noteId': noteId,
      'difficulty': difficulty,
      'sourceFile': sourceFile,
    });
    final list = (raw as List<dynamic>? ?? <dynamic>[])
        .map((e) => Map<String, Object?>.from(e as Map))
        .map(QuestionModel.fromMap)
        .toList();
    return list;
  }

  Future<List<QuestionModel>> getQuestionsBySourceFile(
    String sourceFile,
  ) async {
    final key = _normalizedSourceFileKey(sourceFile);
    if (key.isEmpty) {
      return const <QuestionModel>[];
    }
    if (!_cachingEnabled) {
      final raw = await _channel.invokeMethod<dynamic>(
        'getQuestionsBySourceFile',
        {'sourceFile': sourceFile},
      );
      return (raw as List<dynamic>? ?? <dynamic>[])
          .map((e) => Map<String, Object?>.from(e as Map))
          .map(QuestionModel.fromMap)
          .toList(growable: false);
    }
    final cached = _questionsBySourceCache[key];
    if (cached != null) {
      return _copyList(cached);
    }
    final inFlight = _questionsBySourceInFlight[key];
    if (inFlight != null) {
      return _copyList(await inFlight);
    }
    final future = () async {
      final raw = await _channel.invokeMethod<dynamic>(
        'getQuestionsBySourceFile',
        {'sourceFile': sourceFile},
      );
      final list = (raw as List<dynamic>? ?? <dynamic>[])
          .map((e) => Map<String, Object?>.from(e as Map))
          .map(QuestionModel.fromMap)
          .toList(growable: false);
      _questionsBySourceCache[key] = list;
      return list;
    }();
    _questionsBySourceInFlight[key] = future;
    try {
      return _copyList(await future);
    } finally {
      _questionsBySourceInFlight.remove(key);
    }
  }

  Future<List<QuestionModel>> getQuestionsBySourceFiles(
    List<String> sourceFiles,
  ) async {
    final normalized = sourceFiles
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList(growable: false);

    if (normalized.isEmpty) {
      return const <QuestionModel>[];
    }

    final batches = await Future.wait(normalized.map(getQuestionsBySourceFile));

    final merged = <QuestionModel>[];
    final seen = <String>{};
    for (final batch in batches) {
      for (final question in batch) {
        final key = question.id != null
            ? 'id:${question.id}'
            : '${question.noteId}|${question.sourceFile ?? ''}|${question.question.trim().toLowerCase()}|${question.correctIndex}';
        if (seen.add(key)) {
          merged.add(question);
        }
      }
    }
    return merged;
  }

  Future<bool> updateQuestion(QuestionModel question) async {
    final raw = await _channel.invokeMethod<dynamic>('updateQuestion', {
      'question': question.toMap(),
    });
    if (raw == true) {
      _invalidateQuestionCaches(sourceFile: question.sourceFile);
      _notifyQuizSetCatalogChanged();
    }
    return raw == true;
  }

  Future<bool> deleteQuestionById(int id, {String? sourceFile}) async {
    final raw = await _channel.invokeMethod<dynamic>('deleteQuestionById', {
      'id': id,
    });
    if (raw == true) {
      _invalidateQuestionCaches(sourceFile: sourceFile);
      _notifyQuizSetCatalogChanged();
    }
    return raw == true;
  }

  Future<void> deleteQuestionsBySourceFile(String sourceFile) async {
    await _channel.invokeMethod<void>('deleteQuestionsBySourceFile', {
      'sourceFile': sourceFile,
    });
    _invalidateQuestionCaches(sourceFile: sourceFile);
    _notifyQuizSetCatalogChanged();
  }

  Future<int> insertStudyFile(StudyFileModel file) async {
    final id = await _channel.invokeMethod<int>('insertStudyFile', {
      'studyFile': file.toMap(),
    });
    _invalidateStudyFileCache();
    _notifyQuizSetCatalogChanged();
    return id ?? 0;
  }

  Future<List<StudyFileModel>> getStudyFiles() async {
    if (!_cachingEnabled) {
      final raw = await _channel.invokeMethod<dynamic>('getStudyFiles');
      final files = (raw as List<dynamic>? ?? <dynamic>[])
          .map((e) => Map<String, Object?>.from(e as Map))
          .map(StudyFileModel.fromMap)
          .toList(growable: false);
      return StudyFileIntegrityService.deduplicateFiles(files);
    }
    final cached = _studyFilesCache;
    if (cached != null) {
      return _copyList(cached);
    }
    final inFlight = _studyFilesInFlight;
    if (inFlight != null) {
      return _copyList(await inFlight);
    }
    final future = () async {
      final raw = await _channel.invokeMethod<dynamic>('getStudyFiles');
      final files = (raw as List<dynamic>? ?? <dynamic>[])
          .map((e) => Map<String, Object?>.from(e as Map))
          .map(StudyFileModel.fromMap)
          .toList(growable: false);
      final deduplicated = StudyFileIntegrityService.deduplicateFiles(files);
      _studyFilesCache = deduplicated;
      return deduplicated;
    }();
    _studyFilesInFlight = future;
    try {
      return _copyList(await future);
    } finally {
      _studyFilesInFlight = null;
    }
  }

  Future<bool> updateStudyFileQuizSet({
    required int id,
    required String oldFileName,
    required String fileName,
    required String fileType,
    required String extractedText,
  }) async {
    final raw = await _channel.invokeMethod<dynamic>('updateStudyFileQuizSet', {
      'studyFile': {
        'id': id,
        'old_file_name': oldFileName,
        'file_name': fileName,
        'file_type': fileType,
        'extracted_text': extractedText,
      },
    });
    if (raw == true) {
      _invalidateStudyFileCache();
      _invalidateQuestionCaches(
        sourceFile: fileName,
        oldSourceFile: oldFileName,
      );
      _notifyQuizSetCatalogChanged();
    }
    return raw == true;
  }

  Future<void> deleteSourceFileQuizSet(String fileName) async {
    await _channel.invokeMethod<void>('deleteSourceFileQuizSet', {
      'fileName': fileName,
    });
    _invalidateStudyFileCache();
    _invalidateQuestionCaches(sourceFile: fileName);
    _notifyQuizSetCatalogChanged();
  }

  Future<void> upsertLockedApp(LockedAppModel app) async {
    await _channel.invokeMethod<void>('upsertLockedApp', {
      'lockedApp': app.toMap(),
    });
    _invalidateLockedAppsCache();
  }

  Future<List<LockedAppModel>> getLockedApps() async {
    if (!_cachingEnabled) {
      final raw = await _channel.invokeMethod<dynamic>('getLockedApps');
      return (raw as List<dynamic>? ?? <dynamic>[])
          .map((e) => Map<String, Object?>.from(e as Map))
          .map(LockedAppModel.fromMap)
          .toList(growable: false);
    }
    final cached = _lockedAppsCache;
    if (cached != null) {
      return _copyList(cached);
    }
    final inFlight = _lockedAppsInFlight;
    if (inFlight != null) {
      return _copyList(await inFlight);
    }
    final future = () async {
      final raw = await _channel.invokeMethod<dynamic>('getLockedApps');
      final list = (raw as List<dynamic>? ?? <dynamic>[])
          .map((e) => Map<String, Object?>.from(e as Map))
          .map(LockedAppModel.fromMap)
          .toList(growable: false);
      _lockedAppsCache = list;
      return list;
    }();
    _lockedAppsInFlight = future;
    try {
      return _copyList(await future);
    } finally {
      _lockedAppsInFlight = null;
    }
  }

  Future<void> setTemporaryUnlock(String packageName, DateTime until) async {
    await _channel.invokeMethod<void>('setTemporaryUnlock', {
      'packageName': packageName,
      'until': until.toUtc().toIso8601String(),
    });
    _invalidateLockedAppsCache();
  }

  Future<void> clearTemporaryUnlock(String packageName) async {
    await _channel.invokeMethod<void>('clearTemporaryUnlock', {
      'packageName': packageName,
    });
    _invalidateLockedAppsCache();
  }

  Future<void> recordStudyStat({required bool correct}) async {
    await _channel.invokeMethod<void>('recordStudyStat', {'correct': correct});
  }

  Future<void> recordStudyAttempt({
    required bool correct,
    required String difficulty,
    String? sourceFile,
  }) async {
    await _channel.invokeMethod<void>('recordStudyAttempt', {
      'correct': correct,
      'difficulty': difficulty,
      'sourceFile': sourceFile,
    });
  }

  Future<void> recordQuizSessionDuration({
    required DateTime startedAt,
    required DateTime endedAt,
  }) async {
    await _channel.invokeMethod<void>('recordQuizSessionDuration', {
      'startedAt': startedAt.toUtc().toIso8601String(),
      'endedAt': endedAt.toUtc().toIso8601String(),
    });
  }

  Future<List<DifficultyAnalyticsModel>> getDifficultyAnalytics() async {
    final raw = await _channel.invokeMethod<dynamic>('getDifficultyAnalytics');
    return (raw as List<dynamic>? ?? <dynamic>[])
        .map((e) => Map<String, Object?>.from(e as Map))
        .map(
          (m) => DifficultyAnalyticsModel(
            difficulty: (m['difficulty'] as String?) ?? 'unknown',
            totalAttempts: (m['total_attempts'] as int?) ?? 0,
            correctAttempts: (m['correct_attempts'] as int?) ?? 0,
          ),
        )
        .toList();
  }

  Future<StudyStatModel?> getTodayStats() async {
    final raw = await _channel.invokeMethod<dynamic>('getTodayStats');
    if (raw == null) {
      return null;
    }
    final map = Map<String, Object?>.from(raw as Map);
    return StudyStatModel(
      id: map['id'] as int?,
      dateKey:
          (map['date_key'] as String?) ??
          DateTime.now().toIso8601String().split('T').first,
      questionsAnswered: (map['questions_answered'] as int?) ?? 0,
      questionsCorrect: (map['questions_correct'] as int?) ?? 0,
      distractionSecondsPrevented:
          (map['distraction_seconds_prevented'] as int?) ?? 0,
      streak: (map['streak'] as int?) ?? 0,
      quizSecondsSpent: (map['quiz_seconds_spent'] as int?) ?? 0,
      targetAppSecondsSpent: (map['target_app_seconds_spent'] as int?) ?? 0,
    );
  }

  Future<List<StudyStatModel>> getStudyStatsRange({required int days}) async {
    final raw = await _channel.invokeMethod<dynamic>('getStudyStatsRange', {
      'days': days,
    });

    final rows = (raw as List<dynamic>? ?? <dynamic>[])
        .map((e) => Map<String, Object?>.from(e as Map))
        .map(
          (map) => StudyStatModel(
            id: map['id'] as int?,
            dateKey: (map['date_key'] as String?) ?? '',
            questionsAnswered: (map['questions_answered'] as int?) ?? 0,
            questionsCorrect: (map['questions_correct'] as int?) ?? 0,
            distractionSecondsPrevented:
                (map['distraction_seconds_prevented'] as int?) ?? 0,
            streak: (map['streak'] as int?) ?? 0,
            quizSecondsSpent: (map['quiz_seconds_spent'] as int?) ?? 0,
            targetAppSecondsSpent:
                (map['target_app_seconds_spent'] as int?) ?? 0,
          ),
        )
        .toList();
    return rows;
  }
}
