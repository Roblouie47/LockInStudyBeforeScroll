import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/study_file_integrity_service.dart';

class DatabaseHelper {
  DatabaseHelper._();

  static final DatabaseHelper instance = DatabaseHelper._();
  static const MethodChannel _channel = MethodChannel('lockin/native');

  Future<int> insertNote(NoteModel note) async {
    final id = await _channel.invokeMethod<int>('insertNote', {
      'note': note.toMap(),
    });
    return id ?? 0;
  }

  Future<List<NoteModel>> getNotes() async {
    final raw = await _channel.invokeMethod<dynamic>('getNotes');
    final list = (raw as List<dynamic>? ?? <dynamic>[])
        .map((e) => Map<String, Object?>.from(e as Map))
        .map(NoteModel.fromMap)
        .toList();
    return list;
  }

  Future<void> deleteNote(int id) async {
    await _channel.invokeMethod<void>('deleteNote', {'id': id});
  }

  Future<bool> updateNote(NoteModel note) async {
    final raw = await _channel.invokeMethod<dynamic>('updateNote', {
      'note': note.toMap(),
    });
    return raw == true;
  }

  Future<void> insertQuestions(List<QuestionModel> questions) async {
    await _channel.invokeMethod<void>('insertQuestions', {
      'questions': questions.map((e) => e.toMap()).toList(),
    });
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
    final raw = await _channel.invokeMethod<dynamic>(
      'getQuestionsBySourceFile',
      {'sourceFile': sourceFile},
    );
    final list = (raw as List<dynamic>? ?? <dynamic>[])
        .map((e) => Map<String, Object?>.from(e as Map))
        .map(QuestionModel.fromMap)
        .toList();
    return list;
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
    return raw == true;
  }

  Future<void> deleteQuestionsBySourceFile(String sourceFile) async {
    await _channel.invokeMethod<void>('deleteQuestionsBySourceFile', {
      'sourceFile': sourceFile,
    });
  }

  Future<int> insertStudyFile(StudyFileModel file) async {
    final id = await _channel.invokeMethod<int>('insertStudyFile', {
      'studyFile': file.toMap(),
    });
    return id ?? 0;
  }

  Future<List<StudyFileModel>> getStudyFiles() async {
    final raw = await _channel.invokeMethod<dynamic>('getStudyFiles');
    final files = (raw as List<dynamic>? ?? <dynamic>[])
        .map((e) => Map<String, Object?>.from(e as Map))
        .map(StudyFileModel.fromMap)
        .toList();
    return StudyFileIntegrityService.deduplicateFiles(files);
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
    return raw == true;
  }

  Future<void> deleteSourceFileQuizSet(String fileName) async {
    await _channel.invokeMethod<void>('deleteSourceFileQuizSet', {
      'fileName': fileName,
    });
  }

  Future<void> upsertLockedApp(LockedAppModel app) async {
    await _channel.invokeMethod<void>('upsertLockedApp', {
      'lockedApp': app.toMap(),
    });
  }

  Future<List<LockedAppModel>> getLockedApps() async {
    final raw = await _channel.invokeMethod<dynamic>('getLockedApps');
    final list = (raw as List<dynamic>? ?? <dynamic>[])
        .map((e) => Map<String, Object?>.from(e as Map))
        .map(LockedAppModel.fromMap)
        .toList();
    return list;
  }

  Future<void> setTemporaryUnlock(String packageName, DateTime until) async {
    await _channel.invokeMethod<void>('setTemporaryUnlock', {
      'packageName': packageName,
      'until': until.toUtc().toIso8601String(),
    });
  }

  Future<void> clearTemporaryUnlock(String packageName) async {
    await _channel.invokeMethod<void>('clearTemporaryUnlock', {
      'packageName': packageName,
    });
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
