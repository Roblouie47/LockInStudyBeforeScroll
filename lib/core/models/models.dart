import 'dart:convert';

import '../smart_quiz/smart_quiz_models.dart';

String _asTrimmedString(Object? value, {String fallback = ''}) {
  if (value == null) {
    return fallback;
  }
  final normalized = value is String ? value.trim() : '$value'.trim();
  return normalized.isEmpty ? fallback : normalized;
}

String? _asNullableTrimmedString(Object? value) {
  final normalized = _asTrimmedString(value);
  return normalized.isEmpty ? null : normalized;
}

int _asInt(Object? value, {int fallback = 0}) {
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value.trim()) ?? fallback;
  }
  return fallback;
}

int? _asIntOrNull(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value.trim());
  }
  return null;
}

bool _asBool(Object? value, {bool fallback = false}) {
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  if (value is String) {
    final normalized = value.trim().toLowerCase();
    if (normalized == 'true' || normalized == '1') {
      return true;
    }
    if (normalized == 'false' || normalized == '0') {
      return false;
    }
  }
  return fallback;
}

DateTime _asDateTime(Object? value, {DateTime? fallback}) {
  return _asDateTimeOrNull(value) ?? fallback ?? DateTime.now();
}

DateTime? _asDateTimeOrNull(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is DateTime) {
    return value;
  }
  if (value is num) {
    return DateTime.fromMillisecondsSinceEpoch(value.toInt());
  }
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final asMillis = int.tryParse(trimmed);
    if (asMillis != null) {
      return DateTime.fromMillisecondsSinceEpoch(asMillis);
    }
    return DateTime.tryParse(trimmed);
  }
  return null;
}

class NoteModel {
  NoteModel({
    this.id,
    required this.title,
    required this.content,
    required this.sourceType,
    required this.createdAt,
  });

  final int? id;
  final String title;
  final String content;
  final String sourceType;
  final DateTime createdAt;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'title': title,
      'content': content,
      'source_type': sourceType,
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory NoteModel.fromMap(Map<String, Object?> map) {
    return NoteModel(
      id: _asIntOrNull(map['id']),
      title: _asTrimmedString(map['title'], fallback: 'Untitled note'),
      content: _asTrimmedString(map['content']),
      sourceType: _asTrimmedString(map['source_type'], fallback: 'manual'),
      createdAt: _asDateTime(map['created_at']),
    );
  }
}

class QuestionModel {
  QuestionModel({
    this.id,
    required this.noteId,
    required this.question,
    required List<String> options,
    required this.correctIndex,
    this.difficulty = 'medium',
    this.sourceFile,
    this.traceability,
    this.questionTypeId,
    this.answerPayload,
  }) : options = _normalizedOptions(options);

  final int? id;
  final int noteId;
  final String question;
  final List<String> options;
  final int correctIndex;
  final String difficulty;
  final String? sourceFile;
  final QuizSourceTraceModel? traceability;
  final String? questionTypeId;
  final Map<String, Object?>? answerPayload;

  static List<String> _normalizedOptions(List<String> options) {
    final normalized = List<String>.from(
      options.map((option) => option.trimRight()),
      growable: true,
    );
    while (normalized.length < 4) {
      normalized.add('');
    }
    return normalized.take(4).toList(growable: false);
  }

  List<String> get nonEmptyOptions => options
      .map((option) => option.trim())
      .where((option) => option.isNotEmpty)
      .toList(growable: false);

  List<int> get correctIndices {
    final raw = answerPayload?['correct_indices'];
    if (raw is List) {
      final indices =
          raw
              .map(
                (value) =>
                    value is num ? value.toInt() : int.tryParse('$value'),
              )
              .whereType<int>()
              .where((value) => value >= 0 && value < options.length)
              .toSet()
              .toList(growable: false)
            ..sort();
      if (indices.isNotEmpty) {
        return indices;
      }
    }
    return correctIndex >= 0 && correctIndex < options.length
        ? [correctIndex]
        : const <int>[];
  }

  String? get flashcardFront => answerPayload?['flashcard_front'] as String?;

  String? get flashcardBack => answerPayload?['flashcard_back'] as String?;

  List<String> get acceptableAnswers {
    final values = <String>{};
    final raw = answerPayload?['acceptable_answers'];
    if (raw is List) {
      for (final value in raw) {
        final normalized = '$value'.trim();
        if (normalized.isNotEmpty) {
          values.add(normalized);
        }
      }
    }
    if (values.isEmpty &&
        correctIndex >= 0 &&
        correctIndex < options.length &&
        options[correctIndex].trim().isNotEmpty) {
      values.add(options[correctIndex].trim());
    }
    return values.toList(growable: false);
  }

  String? get evaluationReferenceAnswer {
    final fromPayload =
        (answerPayload?['reference_answer'] as String?)?.trim() ??
        (answerPayload?['expected_answer'] as String?)?.trim() ??
        (answerPayload?['sample_answer'] as String?)?.trim();
    if (fromPayload != null && fromPayload.isNotEmpty) {
      return fromPayload;
    }
    if (correctIndex >= 0 &&
        correctIndex < options.length &&
        options[correctIndex].trim().isNotEmpty) {
      return options[correctIndex].trim();
    }
    return null;
  }

  List<String> get evaluationKeywords {
    final raw = answerPayload?['expected_keywords'];
    if (raw is List) {
      return raw
          .map((value) => '$value'.trim())
          .where((value) => value.isNotEmpty)
          .toList(growable: false);
    }
    return const <String>[];
  }

  List<Map<String, String>> get matchingPairs {
    final raw = answerPayload?['matching_pairs'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map(
            (entry) => <String, String>{
              'left': '${entry['left'] ?? ''}'.trim(),
              'right': '${entry['right'] ?? ''}'.trim(),
            },
          )
          .where(
            (entry) => entry['left']!.isNotEmpty && entry['right']!.isNotEmpty,
          )
          .toList(growable: false);
    }
    return const <Map<String, String>>[];
  }

  List<String> get matchingLeftItems {
    final fromPairs = matchingPairs
        .map((entry) => entry['left']!)
        .toList(growable: false);
    if (fromPairs.isNotEmpty) {
      return fromPairs;
    }
    final raw = answerPayload?['left_items'];
    if (raw is List) {
      return raw
          .map((value) => '$value'.trim())
          .where((value) => value.isNotEmpty)
          .toList(growable: false);
    }
    return const <String>[];
  }

  List<String> get matchingRightItems {
    final fromPairs = matchingPairs
        .map((entry) => entry['right']!)
        .toSet()
        .toList(growable: false);
    if (fromPairs.isNotEmpty) {
      return fromPairs;
    }
    final raw = answerPayload?['right_items'];
    if (raw is List) {
      return raw
          .map((value) => '$value'.trim())
          .where((value) => value.isNotEmpty)
          .toList(growable: false);
    }
    return nonEmptyOptions;
  }

  Map<String, Object?> toMap() {
    final paddedOptions = List<String>.from(options.take(4), growable: true);
    while (paddedOptions.length < 4) {
      paddedOptions.add('');
    }
    return {
      'id': id,
      'note_id': noteId,
      'question_text': question,
      'option_a': paddedOptions[0],
      'option_b': paddedOptions[1],
      'option_c': paddedOptions[2],
      'option_d': paddedOptions[3],
      'correct_option': correctIndex,
      'difficulty': difficulty,
      'source_file': sourceFile,
      'trace_payload': traceability == null
          ? null
          : jsonEncode(traceability!.toMap()),
      'question_type': questionTypeId,
      'answer_payload': answerPayload == null
          ? null
          : jsonEncode(answerPayload),
    };
  }

  factory QuestionModel.fromMap(Map<String, Object?> map) {
    QuizSourceTraceModel? traceability;
    Map<String, Object?>? answerPayload;
    final tracePayload = map['trace_payload'];
    if (tracePayload is String && tracePayload.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(tracePayload);
        if (decoded is Map<String, dynamic>) {
          traceability = QuizSourceTraceModel.fromMap(
            Map<String, Object?>.from(decoded),
          );
        }
      } catch (_) {}
    } else if (tracePayload is Map) {
      traceability = QuizSourceTraceModel.fromMap(
        Map<String, Object?>.from(tracePayload),
      );
    }
    final rawAnswerPayload = map['answer_payload'];
    if (rawAnswerPayload is String && rawAnswerPayload.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAnswerPayload);
        if (decoded is Map<String, dynamic>) {
          answerPayload = Map<String, Object?>.from(decoded);
        }
      } catch (_) {}
    } else if (rawAnswerPayload is Map) {
      answerPayload = Map<String, Object?>.from(rawAnswerPayload);
    }
    return QuestionModel(
      id: _asIntOrNull(map['id']),
      noteId: _asInt(map['note_id']),
      question: _asTrimmedString(map['question_text']),
      options: [
        _asTrimmedString(map['option_a']),
        _asTrimmedString(map['option_b']),
        _asTrimmedString(map['option_c']),
        _asTrimmedString(map['option_d']),
      ],
      correctIndex: _asInt(map['correct_option']),
      difficulty: _asTrimmedString(map['difficulty'], fallback: 'medium'),
      sourceFile: _asNullableTrimmedString(map['source_file']),
      traceability: traceability,
      questionTypeId: _asNullableTrimmedString(map['question_type']),
      answerPayload: answerPayload,
    );
  }
}

class ExtractedImageModel {
  const ExtractedImageModel({
    required this.path,
    required this.sourceFileName,
    this.mimeType,
    this.width,
    this.height,
    this.ocrSourceTag,
  });

  final String path;
  final String sourceFileName;
  final String? mimeType;
  final int? width;
  final int? height;
  final String? ocrSourceTag;

  ExtractedImageModel copyWith({
    String? path,
    String? sourceFileName,
    String? mimeType,
    int? width,
    int? height,
    String? ocrSourceTag,
  }) {
    return ExtractedImageModel(
      path: path ?? this.path,
      sourceFileName: sourceFileName ?? this.sourceFileName,
      mimeType: mimeType ?? this.mimeType,
      width: width ?? this.width,
      height: height ?? this.height,
      ocrSourceTag: ocrSourceTag ?? this.ocrSourceTag,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'path': path,
      'source_file_name': sourceFileName,
      'mime_type': mimeType,
      'width': width,
      'height': height,
      'ocr_source_tag': ocrSourceTag,
    };
  }

  factory ExtractedImageModel.fromMap(Map<String, Object?> map) {
    return ExtractedImageModel(
      path: _asTrimmedString(map['path']),
      sourceFileName: _asTrimmedString(map['source_file_name']),
      mimeType: _asNullableTrimmedString(map['mime_type']),
      width: (map['width'] as num?)?.toInt(),
      height: (map['height'] as num?)?.toInt(),
      ocrSourceTag: _asNullableTrimmedString(map['ocr_source_tag']),
    );
  }
}

class StudyFileModel {
  StudyFileModel({
    this.id,
    required this.fileName,
    required this.fileType,
    required this.extractedText,
    required this.createdAt,
    this.extractedImages = const <ExtractedImageModel>[],
  });

  final int? id;
  final String fileName;
  final String fileType;
  final String extractedText;
  final DateTime createdAt;
  final List<ExtractedImageModel> extractedImages;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'file_name': fileName,
      'file_type': fileType,
      'extracted_text': extractedText,
      'extracted_images': extractedImages
          .map((image) => image.toMap())
          .toList(growable: false),
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory StudyFileModel.fromMap(Map<String, Object?> map) {
    final extractedImages = _parseExtractedImages(map['extracted_images']);
    return StudyFileModel(
      id: _asIntOrNull(map['id']),
      fileName: _asTrimmedString(map['file_name'], fallback: 'Unknown'),
      fileType: _asTrimmedString(map['file_type'], fallback: 'text'),
      extractedText: _asTrimmedString(map['extracted_text']),
      createdAt: _asDateTime(map['created_at']),
      extractedImages: extractedImages,
    );
  }

  static List<ExtractedImageModel> _parseExtractedImages(Object? raw) {
    if (raw == null) {
      return const <ExtractedImageModel>[];
    }

    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        return const <ExtractedImageModel>[];
      }
      try {
        final decoded = jsonDecode(trimmed);
        return _parseExtractedImages(decoded);
      } catch (_) {
        return const <ExtractedImageModel>[];
      }
    }

    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((entry) => Map<String, Object?>.from(entry))
          .map(ExtractedImageModel.fromMap)
          .where((image) => image.path.isNotEmpty)
          .toList(growable: false);
    }

    return const <ExtractedImageModel>[];
  }
}

class LockedAppModel {
  LockedAppModel({
    this.id,
    required this.packageName,
    required this.appName,
    required this.isLocked,
    this.temporaryUnlockUntil,
  });

  final int? id;
  final String packageName;
  final String appName;
  final bool isLocked;
  final DateTime? temporaryUnlockUntil;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'package_name': packageName,
      'app_name': appName,
      'is_locked': isLocked ? 1 : 0,
      'temporary_unlock_until': temporaryUnlockUntil?.toIso8601String(),
    };
  }

  factory LockedAppModel.fromMap(Map<String, Object?> map) {
    return LockedAppModel(
      id: _asIntOrNull(map['id']),
      packageName: _asTrimmedString(map['package_name']),
      appName: _asTrimmedString(map['app_name'], fallback: 'App'),
      isLocked: _asBool(map['is_locked'], fallback: true),
      temporaryUnlockUntil: _asDateTimeOrNull(map['temporary_unlock_until']),
    );
  }
}

class StudyStatModel {
  StudyStatModel({
    this.id,
    required this.dateKey,
    required this.questionsAnswered,
    required this.questionsCorrect,
    required this.distractionSecondsPrevented,
    required this.streak,
    this.quizSecondsSpent = 0,
    this.targetAppSecondsSpent = 0,
  });

  final int? id;
  final String dateKey;
  final int questionsAnswered;
  final int questionsCorrect;
  final int distractionSecondsPrevented;
  final int streak;
  final int quizSecondsSpent;
  final int targetAppSecondsSpent;

  int get totalTrackedUsageSeconds => quizSecondsSpent + targetAppSecondsSpent;

  double get quizUsageShare {
    if (totalTrackedUsageSeconds <= 0) {
      return 0;
    }
    return quizSecondsSpent / totalTrackedUsageSeconds;
  }

  double get targetAppUsageShare {
    if (totalTrackedUsageSeconds <= 0) {
      return 0;
    }
    return targetAppSecondsSpent / totalTrackedUsageSeconds;
  }
}

class DifficultyAnalyticsModel {
  DifficultyAnalyticsModel({
    required this.difficulty,
    required this.totalAttempts,
    required this.correctAttempts,
  });

  final String difficulty;
  final int totalAttempts;
  final int correctAttempts;

  double get successRate {
    if (totalAttempts == 0) {
      return 0;
    }
    return correctAttempts / totalAttempts;
  }
}

class MissedQuizReviewModel {
  MissedQuizReviewModel({
    required this.id,
    required this.question,
    required this.options,
    required this.correctAnswer,
    required this.questionTypeId,
    required this.difficulty,
    required this.attempts,
    required this.correctAttempts,
    required this.missedAttempts,
    required this.topics,
    this.lastUserAnswer,
    this.sourceFile,
    this.lastAttemptAt,
    this.lastMissedAt,
  });

  final String id;
  final String question;
  final List<String> options;
  final String correctAnswer;
  final String questionTypeId;
  final String difficulty;
  final int attempts;
  final int correctAttempts;
  final int missedAttempts;
  final List<String> topics;
  final String? lastUserAnswer;
  final String? sourceFile;
  final DateTime? lastAttemptAt;
  final DateTime? lastMissedAt;

  double get accuracy => attempts == 0 ? 0 : correctAttempts / attempts;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'question': question,
      'options': options,
      'correct_answer': correctAnswer,
      'question_type_id': questionTypeId,
      'difficulty': difficulty,
      'attempts': attempts,
      'correct_attempts': correctAttempts,
      'missed_attempts': missedAttempts,
      'topics': topics,
      'last_user_answer': lastUserAnswer,
      'source_file': sourceFile,
      'last_attempt_at_ms': lastAttemptAt?.millisecondsSinceEpoch,
      'last_missed_at_ms': lastMissedAt?.millisecondsSinceEpoch,
    };
  }

  factory MissedQuizReviewModel.fromMap(Map<String, Object?> map) {
    final rawOptions = map['options'];
    final rawTopics = map['topics'];
    return MissedQuizReviewModel(
      id: '${map['id'] ?? ''}',
      question: '${map['question'] ?? ''}',
      options: rawOptions is List
          ? rawOptions
                .map((value) => '$value'.trim())
                .where((value) => value.isNotEmpty)
                .toList(growable: false)
          : const <String>[],
      correctAnswer: '${map['correct_answer'] ?? ''}',
      questionTypeId: '${map['question_type_id'] ?? ''}',
      difficulty: '${map['difficulty'] ?? 'medium'}',
      attempts: (map['attempts'] as num?)?.toInt() ?? 0,
      correctAttempts: (map['correct_attempts'] as num?)?.toInt() ?? 0,
      missedAttempts: (map['missed_attempts'] as num?)?.toInt() ?? 0,
      topics: rawTopics is List
          ? rawTopics
                .map((value) => '$value'.trim())
                .where((value) => value.isNotEmpty)
                .toList(growable: false)
          : const <String>[],
      lastUserAnswer: _asNullableTrimmedString(map['last_user_answer']),
      sourceFile: _asNullableTrimmedString(map['source_file']),
      lastAttemptAt: (map['last_attempt_at_ms'] as num?) == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              (map['last_attempt_at_ms'] as num).toInt(),
            ),
      lastMissedAt: (map['last_missed_at_ms'] as num?) == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              (map['last_missed_at_ms'] as num).toInt(),
            ),
    );
  }
}

class MonitoringDiagnosticsModel {
  MonitoringDiagnosticsModel({
    required this.loopCount,
    required this.averagePollDelayMs,
    required this.lockTriggers,
    required this.usedHeapMb,
    required this.processPssMb,
    required this.batteryPercent,
    required this.monitorProfile,
    this.lastTriggerAt,
  });

  final int loopCount;
  final double averagePollDelayMs;
  final int lockTriggers;
  final double usedHeapMb;
  final double processPssMb;
  final int batteryPercent;
  final String monitorProfile;
  final DateTime? lastTriggerAt;

  factory MonitoringDiagnosticsModel.fromMap(Map<String, Object?> map) {
    return MonitoringDiagnosticsModel(
      loopCount: _asInt(map['loop_count']),
      averagePollDelayMs: (map['avg_poll_delay_ms'] as num?)?.toDouble() ?? 0,
      lockTriggers: _asInt(map['lock_triggers']),
      usedHeapMb: (map['used_heap_mb'] as num?)?.toDouble() ?? 0,
      processPssMb: (map['process_pss_mb'] as num?)?.toDouble() ?? 0,
      batteryPercent: _asInt(map['battery_percent'], fallback: -1),
      monitorProfile: _asTrimmedString(
        map['monitor_profile'],
        fallback: 'unknown',
      ),
      lastTriggerAt: _asDateTimeOrNull(map['last_trigger_at']),
    );
  }
}

class MonitoringHealthModel {
  MonitoringHealthModel({
    required this.isRunning,
    required this.lastHeartbeatAtMs,
    this.protectionEnabled = false,
    this.monitorFailure,
  });

  final bool isRunning;
  final bool protectionEnabled;
  final String? monitorFailure;
  final int lastHeartbeatAtMs;

  DateTime? get lastHeartbeatAt {
    if (lastHeartbeatAtMs <= 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(lastHeartbeatAtMs);
  }

  bool isHealthy({Duration maxHeartbeatAge = const Duration(seconds: 20)}) {
    if (!isRunning) {
      return false;
    }
    final heartbeat = lastHeartbeatAt;
    if (heartbeat == null) {
      return false;
    }
    final age = DateTime.now().difference(heartbeat);
    return age <= maxHeartbeatAge;
  }

  factory MonitoringHealthModel.fromMap(Map<String, Object?> map) {
    return MonitoringHealthModel(
      isRunning: _asBool(map['is_running']),
      protectionEnabled: _asBool(map['protection_enabled']),
      monitorFailure: map['monitor_failure'] as String?,
      lastHeartbeatAtMs: (map['last_heartbeat_at_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

class LaunchSuccessMetricsModel {
  LaunchSuccessMetricsModel({
    required this.day1ActivationRate,
    required this.firstSessionSuccessRate,
    required this.crashFreeUsersRate,
    required this.anrRate,
    required this.crashFreeUsersTarget,
    required this.anrTargetMax,
    required this.startupBudgetMs,
    required this.averageStartupTimeMs,
    required this.p95StartupTimeMs,
    required this.longSessionMemoryP95Mb,
    required this.longSessionBatteryDrainPerHour,
    required this.sampledSessionCount,
    required this.retention7DayPaidRate,
    required this.refundRate,
    required this.topRefundReasons,
    required this.averageRatingTrend,
    required this.topComplaintThemes,
  });

  final double day1ActivationRate;
  final double firstSessionSuccessRate;
  final double crashFreeUsersRate;
  final double anrRate;
  final double crashFreeUsersTarget;
  final double anrTargetMax;
  final int startupBudgetMs;
  final double averageStartupTimeMs;
  final double p95StartupTimeMs;
  final double longSessionMemoryP95Mb;
  final double longSessionBatteryDrainPerHour;
  final int sampledSessionCount;
  final double retention7DayPaidRate;
  final double refundRate;
  final List<String> topRefundReasons;
  final List<String> averageRatingTrend;
  final List<String> topComplaintThemes;

  bool get isCrashFreeTargetMet => crashFreeUsersRate >= crashFreeUsersTarget;

  bool get isAnrTargetMet => anrRate < anrTargetMax;

  bool get isStartupBudgetMet => p95StartupTimeMs <= startupBudgetMs;
}

class SyncQueueItem {
  SyncQueueItem({
    required this.id,
    required this.entityType,
    required this.action,
    required this.payload,
    required this.createdAt,
    this.retryCount = 0,
  });

  final String id;
  final String entityType;
  final String action;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
  final int retryCount;

  String? get entityId => payload['id']?.toString();

  SyncQueueItem copyWith({
    String? id,
    String? entityType,
    String? action,
    Map<String, dynamic>? payload,
    DateTime? createdAt,
    int? retryCount,
  }) {
    return SyncQueueItem(
      id: id ?? this.id,
      entityType: entityType ?? this.entityType,
      action: action ?? this.action,
      payload: payload ?? this.payload,
      createdAt: createdAt ?? this.createdAt,
      retryCount: retryCount ?? this.retryCount,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'entity_type': entityType,
      'action': action,
      'payload': payload,
      'created_at': createdAt.toIso8601String(),
      'retry_count': retryCount,
    };
  }

  factory SyncQueueItem.fromMap(Map<String, dynamic> map) {
    return SyncQueueItem(
      id: _asTrimmedString(map['id']),
      entityType: _asTrimmedString(map['entity_type'], fallback: 'unknown'),
      action: _asTrimmedString(map['action'], fallback: 'upsert'),
      payload: Map<String, dynamic>.from(
        (map['payload'] as Map?) ?? <String, dynamic>{},
      ),
      createdAt:
          _asDateTimeOrNull(map['created_at']) ?? DateTime.now(),
      retryCount: _asInt(map['retry_count']),
    );
  }
}

class SyncStatusModel {
  const SyncStatusModel({
    required this.pendingCount,
    required this.isOnline,
    required this.isSyncEnabled,
    required this.isSyncing,
    this.lastSyncedAt,
    this.lastError,
  });

  final int pendingCount;
  final bool isOnline;
  final bool isSyncEnabled;
  final bool isSyncing;
  final DateTime? lastSyncedAt;
  final String? lastError;
}
