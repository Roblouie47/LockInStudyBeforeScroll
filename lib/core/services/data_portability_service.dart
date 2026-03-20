import 'dart:convert';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../db/database_helper.dart';
import '../models/models.dart';
import '../models/quiz_type.dart';
import 'engagement_retention_service.dart';
import 'quiz_personalization_service.dart';

class StatsNotesExportBundle {
  const StatsNotesExportBundle({
    required this.json,
    required this.notesCount,
    required this.questionCount,
    required this.statsDays,
  });

  final String json;
  final int notesCount;
  final int questionCount;
  final int statsDays;
}

class QuizPackBundle {
  const QuizPackBundle({
    required this.json,
    required this.questionCount,
  });

  final String json;
  final int questionCount;
}

class DataPortabilityService {
  DataPortabilityService._();

  static final DatabaseHelper _db = DatabaseHelper.instance;

  static Future<StatsNotesExportBundle> exportStatsAndNotes() async {
    final notes = await _db.getNotes();
    final questions = await _db.getQuestions();
    final stats = await _db.getStudyStatsRange(days: 365);
    final perType = await QuizPersonalizationService.getPerTypePerformance();
    final weakTopics = await QuizPersonalizationService.getWeakTopics();

    final payload = {
      'format': 'lockin.stats_notes.v1',
      'exported_at': DateTime.now().toIso8601String(),
      'notes': notes
          .map(
            (n) => {
              'id': n.id,
              'title': n.title,
              'content': n.content,
              'source_type': n.sourceType,
              'created_at': n.createdAt.toIso8601String(),
            },
          )
          .toList(),
      'questions': questions
          .map(
            (q) => {
              'id': q.id,
              'note_id': q.noteId,
              'question_text': q.question,
              'options': q.options,
              'correct_index': q.correctIndex,
              'difficulty': q.difficulty,
              'source_file': q.sourceFile,
            },
          )
          .toList(),
      'stats': stats
          .map(
            (s) => {
              'date_key': s.dateKey,
              'questions_answered': s.questionsAnswered,
              'questions_correct': s.questionsCorrect,
              'distraction_seconds_prevented': s.distractionSecondsPrevented,
              'streak': s.streak,
            },
          )
          .toList(),
      'personalization': {
        'per_type': perType
            .map(
              (t) => {
                'type': t.type.name,
                'attempts': t.attempts,
                'correct': t.correct,
                'accuracy': t.accuracy,
              },
            )
            .toList(),
        'weak_topics': weakTopics
            .map(
              (w) => {
                'topic': w.topic,
                'attempts': w.attempts,
                'correct': w.correct,
                'accuracy': w.accuracy,
              },
            )
            .toList(),
      },
    };

    return StatsNotesExportBundle(
      json: const JsonEncoder.withIndent('  ').convert(payload),
      notesCount: notes.length,
      questionCount: questions.length,
      statsDays: stats.length,
    );
  }

  static Future<int> importStatsAndNotes(String jsonSource) async {
    final data = jsonDecode(jsonSource);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid backup format.');
    }

    final format = data['format'] as String?;
    if (format != 'lockin.stats_notes.v1') {
      throw const FormatException('Unsupported backup format version.');
    }

    final notes = (data['notes'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<Map<dynamic, dynamic>>()
        .toList(growable: false);
    final questions = (data['questions'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<Map<dynamic, dynamic>>()
        .toList(growable: false);

    final noteIdMap = <int, int>{};
    var importedNotes = 0;

    for (final row in notes) {
      final oldId = (row['id'] as num?)?.toInt();
      final model = NoteModel(
        title: (row['title'] as String? ?? 'Imported Note').trim().isEmpty
            ? 'Imported Note'
            : (row['title'] as String? ?? 'Imported Note').trim(),
        content: (row['content'] as String? ?? '').trim(),
        sourceType: (row['source_type'] as String? ?? 'import'),
        createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ?? DateTime.now(),
      );
      if (model.content.isEmpty) {
        continue;
      }
      final newId = await _db.insertNote(model);
      importedNotes += 1;
      if (oldId != null) {
        noteIdMap[oldId] = newId;
      }
    }

    final importedQuestions = <QuestionModel>[];
    for (final row in questions) {
      final oldNoteId = (row['note_id'] as num?)?.toInt();
      final mappedNoteId = oldNoteId == null ? null : noteIdMap[oldNoteId];
      if (mappedNoteId == null) {
        continue;
      }
      final options = (row['options'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => e.toString())
          .toList();
      if (options.length < 4) {
        continue;
      }
      importedQuestions.add(
        QuestionModel(
          noteId: mappedNoteId,
          question: (row['question_text'] as String? ?? '').trim(),
          options: options.take(4).toList(growable: false),
          correctIndex: ((row['correct_index'] as num?)?.toInt() ?? 0).clamp(0, 3),
          difficulty: (row['difficulty'] as String? ?? 'medium'),
          sourceFile: row['source_file'] as String?,
          questionTypeId: row['question_type'] as String?,
          answerPayload: row['answer_payload'] is Map
              ? Map<String, Object?>.from(row['answer_payload'] as Map)
              : null,
        ),
      );
    }

    if (importedQuestions.isNotEmpty) {
      await _db.insertQuestions(importedQuestions);
    }

    return importedNotes;
  }

  static Future<QuizPackBundle> exportQuizPack() async {
    final questions = await _db.getQuestions();
    final payload = {
      'format': 'lockin.quiz_pack.v1',
      'exported_at': DateTime.now().toIso8601String(),
      'questions': questions
          .map(
            (q) => {
              'question_text': q.question,
              'options': q.options,
              'correct_index': q.correctIndex,
              'difficulty': q.difficulty,
              'source_file': q.sourceFile,
              'question_type': q.questionTypeId,
              'answer_payload': q.answerPayload,
            },
          )
          .toList(),
    };

    return QuizPackBundle(
      json: const JsonEncoder.withIndent('  ').convert(payload),
      questionCount: questions.length,
    );
  }

  static Future<int> importQuizPack(String jsonSource) async {
    final data = jsonDecode(jsonSource);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid quiz pack format.');
    }
    final format = data['format'] as String?;
    if (format != 'lockin.quiz_pack.v1') {
      throw const FormatException('Unsupported quiz pack format version.');
    }

    final rows = (data['questions'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<Map<dynamic, dynamic>>()
        .toList(growable: false);
    if (rows.isEmpty) {
      return 0;
    }

    final importNoteId = await _db.insertNote(
      NoteModel(
        title: 'Imported Quiz Pack',
        content: 'Questions imported from a portable LockIn quiz pack.',
        sourceType: 'quiz_pack',
        createdAt: DateTime.now(),
      ),
    );

    final questions = <QuestionModel>[];
    for (final row in rows) {
      final question = (row['question_text'] as String? ?? '').trim();
      final options = (row['options'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      if (question.isEmpty || options.length < 4) {
        continue;
      }
      questions.add(
        QuestionModel(
          noteId: importNoteId,
          question: question,
          options: options.take(4).toList(growable: false),
          correctIndex: ((row['correct_index'] as num?)?.toInt() ?? 0).clamp(0, 3),
          difficulty: (row['difficulty'] as String? ?? 'medium'),
          sourceFile: row['source_file'] as String?,
          questionTypeId: row['question_type'] as String?,
          answerPayload: row['answer_payload'] is Map
              ? Map<String, Object?>.from(row['answer_payload'] as Map)
              : null,
        ),
      );
    }

    if (questions.isNotEmpty) {
      await _db.insertQuestions(questions);
    }
    return questions.length;
  }

  static Future<List<int>> buildPdfSummaryReport() async {
    final today = await _db.getTodayStats();
    final weekly = await _db.getStudyStatsRange(days: 7);
    final weakTopics = await QuizPersonalizationService.getWeakTopics();
    final perType = await QuizPersonalizationService.getPerTypePerformance();
    final report = await EngagementRetentionService.buildWeeklyPerformanceReport(
      weekly: weekly,
      typePerformance: perType,
      weakTopics: weakTopics,
    );

    final totalAnswered = weekly.fold<int>(0, (sum, day) => sum + day.questionsAnswered);
    final totalCorrect = weekly.fold<int>(0, (sum, day) => sum + day.questionsCorrect);
    final weeklyAccuracy = totalAnswered == 0 ? 0 : (totalCorrect / totalAnswered) * 100;

    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (context) => [
          pw.Text(
            'LockIn Study Summary',
            style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          pw.Text('Generated: ${DateTime.now().toIso8601String()}'),
          pw.SizedBox(height: 16),
          pw.Text(
            'Today',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.Bullet(text: 'Questions answered: ${today?.questionsAnswered ?? 0}'),
          pw.Bullet(text: 'Correct answers: ${today?.questionsCorrect ?? 0}'),
          pw.Bullet(text: 'Current streak: ${today?.streak ?? 0} day(s)'),
          pw.SizedBox(height: 12),
          pw.Text(
            'Last 7 Days',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.Bullet(text: 'Questions answered: $totalAnswered'),
          pw.Bullet(text: 'Correct answers: $totalCorrect'),
          pw.Bullet(text: 'Accuracy: ${weeklyAccuracy.toStringAsFixed(1)}%'),
          pw.Bullet(
            text: 'Distraction time prevented: ${(weekly.fold<int>(0, (sum, day) => sum + day.distractionSecondsPrevented) / 3600).toStringAsFixed(1)} hour(s)',
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Adaptive Insights',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.Bullet(
            text: weakTopics.isEmpty
                ? 'No weak topics detected yet.'
                : 'Weak topics: ${weakTopics.map((e) => e.topic).join(', ')}',
          ),
          pw.Bullet(
            text: perType.where((p) => p.attempts > 0).isEmpty
                ? 'Per-type performance not available yet.'
                : 'Per-type accuracy: ${perType.where((p) => p.attempts > 0).map((p) => '${p.type.label} ${(p.accuracy * 100).toStringAsFixed(0)}%').join(' | ')}',
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Weekly Summary',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(report),
        ],
      ),
    );

    return doc.save();
  }
}
