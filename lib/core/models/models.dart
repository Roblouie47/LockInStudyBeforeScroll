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
      id: map['id'] as int?,
      title: map['title'] as String,
      content: map['content'] as String,
      sourceType: map['source_type'] as String,
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}

class QuestionModel {
  QuestionModel({
    this.id,
    required this.noteId,
    required this.question,
    required this.options,
    required this.correctIndex,
    this.difficulty = 'medium',
    this.sourceFile,
  });

  final int? id;
  final int noteId;
  final String question;
  final List<String> options;
  final int correctIndex;
  final String difficulty;
  final String? sourceFile;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'note_id': noteId,
      'question_text': question,
      'option_a': options[0],
      'option_b': options[1],
      'option_c': options[2],
      'option_d': options[3],
      'correct_option': correctIndex,
      'difficulty': difficulty,
      'source_file': sourceFile,
    };
  }

  factory QuestionModel.fromMap(Map<String, Object?> map) {
    return QuestionModel(
      id: map['id'] as int?,
      noteId: map['note_id'] as int,
      question: map['question_text'] as String,
      options: [
        map['option_a'] as String,
        map['option_b'] as String,
        map['option_c'] as String,
        map['option_d'] as String,
      ],
      correctIndex: map['correct_option'] as int,
      difficulty: (map['difficulty'] as String?) ?? 'medium',
      sourceFile: map['source_file'] as String?,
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
  });

  final int? id;
  final String fileName;
  final String fileType;
  final String extractedText;
  final DateTime createdAt;

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'file_name': fileName,
      'file_type': fileType,
      'extracted_text': extractedText,
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory StudyFileModel.fromMap(Map<String, Object?> map) {
    return StudyFileModel(
      id: map['id'] as int?,
      fileName: map['file_name'] as String,
      fileType: map['file_type'] as String,
      extractedText: map['extracted_text'] as String,
      createdAt: DateTime.parse(map['created_at'] as String),
    );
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
      id: map['id'] as int?,
      packageName: map['package_name'] as String,
      appName: map['app_name'] as String,
      isLocked: (map['is_locked'] as int) == 1,
      temporaryUnlockUntil: map['temporary_unlock_until'] == null
          ? null
          : DateTime.parse(map['temporary_unlock_until'] as String),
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
  });

  final int? id;
  final String dateKey;
  final int questionsAnswered;
  final int questionsCorrect;
  final int distractionSecondsPrevented;
  final int streak;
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
      loopCount: (map['loop_count'] as int?) ?? 0,
      averagePollDelayMs: (map['avg_poll_delay_ms'] as num?)?.toDouble() ?? 0,
      lockTriggers: (map['lock_triggers'] as int?) ?? 0,
      usedHeapMb: (map['used_heap_mb'] as num?)?.toDouble() ?? 0,
      processPssMb: (map['process_pss_mb'] as num?)?.toDouble() ?? 0,
      batteryPercent: (map['battery_percent'] as int?) ?? -1,
      monitorProfile: (map['monitor_profile'] as String?) ?? 'unknown',
      lastTriggerAt: (map['last_trigger_at'] as String?) == null
          ? null
          : DateTime.tryParse(map['last_trigger_at'] as String),
    );
  }
}

class MonitoringHealthModel {
  MonitoringHealthModel({
    required this.isRunning,
    required this.lastHeartbeatAtMs,
  });

  final bool isRunning;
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
      isRunning: (map['is_running'] as bool?) ?? false,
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
      id: (map['id'] as String?) ?? '',
      entityType: (map['entity_type'] as String?) ?? 'unknown',
      action: (map['action'] as String?) ?? 'upsert',
      payload: Map<String, dynamic>.from((map['payload'] as Map?) ?? <String, dynamic>{}),
      createdAt: DateTime.tryParse((map['created_at'] as String?) ?? '') ?? DateTime.now(),
      retryCount: (map['retry_count'] as int?) ?? 0,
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
