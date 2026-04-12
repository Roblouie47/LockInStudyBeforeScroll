import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/database_helper.dart';
import '../models/quiz_type.dart';
import 'quiz_personalization_service.dart';

class AchievementBadgeSnapshot {
  const AchievementBadgeSnapshot({
    required this.id,
    required this.title,
    required this.description,
    required this.assetPath,
    required this.categoryKey,
    required this.categoryLabel,
    required this.unlocked,
    required this.progressCurrent,
    required this.progressTarget,
    required this.progressText,
    required this.sortOrder,
  });

  final String id;
  final String title;
  final String description;
  final String assetPath;
  final String categoryKey;
  final String categoryLabel;
  final bool unlocked;
  final int progressCurrent;
  final int progressTarget;
  final String progressText;
  final int sortOrder;

  double get completionRatio {
    if (progressTarget <= 0) {
      return 0;
    }
    return (progressCurrent / progressTarget).clamp(0.0, 1.0);
  }

  int get remaining => math.max(0, progressTarget - progressCurrent);
}

class AchievementCategorySnapshot {
  const AchievementCategorySnapshot({
    required this.key,
    required this.label,
    required this.badges,
  });

  final String key;
  final String label;
  final List<AchievementBadgeSnapshot> badges;

  int get unlockedCount => badges.where((badge) => badge.unlocked).length;
  int get totalCount => badges.length;
}

class AchievementSnapshot {
  const AchievementSnapshot({
    required this.categories,
    required this.unlockedCount,
    required this.totalCount,
  });

  final List<AchievementCategorySnapshot> categories;
  final int unlockedCount;
  final int totalCount;

  double get completionRatio {
    if (totalCount <= 0) {
      return 0;
    }
    return unlockedCount / totalCount;
  }

  AchievementBadgeSnapshot? get nextLockedBadge {
    final locked = categories
        .expand((category) => category.badges)
        .where((badge) => !badge.unlocked)
        .toList(growable: false);
    if (locked.isEmpty) {
      return null;
    }
    final sorted = List<AchievementBadgeSnapshot>.from(locked)
      ..sort((left, right) {
        final byRatio = right.completionRatio.compareTo(left.completionRatio);
        if (byRatio != 0) {
          return byRatio;
        }
        final byRemaining = left.remaining.compareTo(right.remaining);
        if (byRemaining != 0) {
          return byRemaining;
        }
        return left.title.compareTo(right.title);
      });
    return sorted.first;
  }
}

class AchievementService {
  AchievementService({
    DatabaseHelper? db,
    Future<SharedPreferences> Function()? sharedPreferencesLoader,
    Future<List<String>> Function()? assetPathLoader,
  }) : _db = db ?? DatabaseHelper.instance,
       _sharedPreferencesLoader =
           sharedPreferencesLoader ?? SharedPreferences.getInstance,
       _assetPathLoader = assetPathLoader ?? _defaultAchievementAssetLoader;

  static final AchievementService instance = AchievementService();

  static const List<String> _categoryFolderOrder = <String>[
    'total quiz answered',
    'Correct answers',
    'Wrong answers',
    'combos',
    'time on quiz',
    'Locked apps',
    'created quiz',
    'Multiple choice',
    'Fill in the blanks',
    'true or false',
    'Identification',
    'Evaluation',
    'Flashcard',
    'matching',
    'Multiple response',
    'Milestone and mastery',
  ];

  static const Map<String, String> _categoryLabelOverrides = <String, String>{
    'total quiz answered': 'Total Quiz Answered',
    'Correct answers': 'Correct Answers',
    'Wrong answers': 'Wrong Answers',
    'combos': 'Combos',
    'time on quiz': 'Time on Quiz',
    'Locked apps': 'Locked Apps',
    'created quiz': 'Created Quiz',
    'Multiple choice': 'Multiple Choice',
    'Fill in the blanks': 'Fill in the Blanks',
    'true or false': 'True or False',
    'Identification': 'Identification',
    'Evaluation': 'Evaluation',
    'Flashcard': 'Flashcard',
    'matching': 'Matching',
    'Multiple response': 'Multiple Response',
    'Milestone and mastery': 'Milestone and Mastery',
  };

  static const Map<String, QuizType> _quizTypeFolderMap = <String, QuizType>{
    'multiple choice': QuizType.multipleChoice,
    'fill in the blanks': QuizType.fillInTheBlanks,
    'true or false': QuizType.trueFalse,
    'identification': QuizType.identification,
    'evaluation': QuizType.evaluation,
    'flashcard': QuizType.flashcard,
    'matching': QuizType.matching,
    'multiple response': QuizType.multipleResponse,
  };

  static const int _sessionLongMinutes = 30;
  static const int _sessionMarathonMinutes = 120;
  static const int _lifetimeStatsDays = 36500;

  static const String _unlockedBadgeIdsKey = 'achievement_unlocked_badges_v2';
  static const String _seenUnlockedBadgeIdsKey =
      'achievement_seen_unlocked_badges_v1';
  static const String _comboCurrentKey = 'achievement_combo_current_v2';
  static const String _comboBestKey = 'achievement_combo_best_v2';
  static const String _editedQuizSetCountKey =
      'achievement_edited_quiz_set_count_v2';
  static const String _regeneratedQuizSetCountKey =
      'achievement_regenerated_quiz_set_count_v2';
  static const String _guidedSetupCompletedKey = 'guided_setup_completed';
  static const String _multiTypeQuizCreatedKey =
      'achievement_multi_type_quiz_created_v2';
  static const String _longSessionCountKey =
      'achievement_long_session_count_v2';
  static const String _marathonSessionCountKey =
      'achievement_marathon_session_count_v2';
  static const String _lateNightSessionCountKey =
      'achievement_late_night_session_count_v2';
  static const String _maxQuizSetCountKey = 'achievement_max_quiz_set_count_v2';
  static const String _maxLockedAppsCountKey =
      'achievement_max_locked_apps_count_v2';
  static const String _totalCreatedQuizSetsKey =
      'achievement_total_created_quiz_sets_v2';
  static const String _everLockedPackagesKey =
      'achievement_ever_locked_packages_v2';

  final DatabaseHelper _db;
  final Future<SharedPreferences> Function() _sharedPreferencesLoader;
  final Future<List<String>> Function() _assetPathLoader;

  List<_AchievementDefinition>? _definitionCache;
  bool _unlockCheckInProgress = false;

  Future<List<AchievementBadgeSnapshot>> checkForNewUnlocks() async {
    if (_unlockCheckInProgress) {
      return const <AchievementBadgeSnapshot>[];
    }
    _unlockCheckInProgress = true;
    try {
      final prefs = await _sharedPreferencesLoader();
      final beforeUnlockedIds =
          (prefs.getStringList(_unlockedBadgeIdsKey) ?? const <String>[])
              .toSet();

      final snapshot = await loadSnapshot();
      final unlockedBadges = snapshot.categories
          .expand((category) => category.badges)
          .where((badge) => badge.unlocked)
          .toList(growable: false);

      final newlyUnlocked =
          unlockedBadges
              .where((badge) => !beforeUnlockedIds.contains(badge.id))
              .toList(growable: false)
            ..sort((left, right) {
              final byCategory = _categoryIndexFor(
                left.categoryKey,
              ).compareTo(_categoryIndexFor(right.categoryKey));
              if (byCategory != 0) {
                return byCategory;
              }
              final bySort = left.sortOrder.compareTo(right.sortOrder);
              if (bySort != 0) {
                return bySort;
              }
              return left.title.compareTo(right.title);
            });

      return newlyUnlocked;
    } finally {
      _unlockCheckInProgress = false;
    }
  }

  Future<int> getUnreadUnlockedCount({AchievementSnapshot? snapshot}) async {
    final activeSnapshot = snapshot ?? await loadSnapshot();
    final unlockedIds = _unlockedBadgeIdsFromSnapshot(activeSnapshot);

    final prefs = await _sharedPreferencesLoader();
    final seenUnlockedIds = _normalizedBadgeIdSet(
      prefs.getStringList(_seenUnlockedBadgeIdsKey),
    );
    final validSeenUnlockedIds = seenUnlockedIds.intersection(unlockedIds);

    if (validSeenUnlockedIds.length != seenUnlockedIds.length) {
      final sortedSeenIds = validSeenUnlockedIds.toList(growable: false)
        ..sort();
      await prefs.setStringList(_seenUnlockedBadgeIdsKey, sortedSeenIds);
    }

    return unlockedIds.difference(validSeenUnlockedIds).length;
  }

  Future<void> markAllUnlockedAsSeen({AchievementSnapshot? snapshot}) async {
    final activeSnapshot = snapshot ?? await loadSnapshot();
    final unlockedIds = _unlockedBadgeIdsFromSnapshot(activeSnapshot);

    final prefs = await _sharedPreferencesLoader();
    final seenUnlockedIds = _normalizedBadgeIdSet(
      prefs.getStringList(_seenUnlockedBadgeIdsKey),
    );

    if (seenUnlockedIds.length == unlockedIds.length &&
        seenUnlockedIds.containsAll(unlockedIds)) {
      return;
    }

    final sortedUnlockedIds = unlockedIds.toList(growable: false)..sort();
    await prefs.setStringList(_seenUnlockedBadgeIdsKey, sortedUnlockedIds);
  }

  Future<AchievementSnapshot> loadSnapshot() async {
    final definitions = await _loadDefinitions();
    if (definitions.isEmpty) {
      return const AchievementSnapshot(
        categories: <AchievementCategorySnapshot>[],
        unlockedCount: 0,
        totalCount: 0,
      );
    }

    final prefs = await _sharedPreferencesLoader();
    final persistedUnlockedIds =
        (prefs.getStringList(_unlockedBadgeIdsKey) ?? const <String>[]).toSet();
    final persistedSeenUnlockedIds = _normalizedBadgeIdSet(
      prefs.getStringList(_seenUnlockedBadgeIdsKey),
    );

    final validBadgeIds = definitions
        .map((definition) => definition.id)
        .toSet();
    final persistedCountBeforePrune = persistedUnlockedIds.length;
    persistedUnlockedIds.removeWhere((id) => !validBadgeIds.contains(id));
    var unlockStateChanged =
        persistedCountBeforePrune != persistedUnlockedIds.length;
    final seenCountBeforePrune = persistedSeenUnlockedIds.length;
    persistedSeenUnlockedIds.removeWhere((id) => !validBadgeIds.contains(id));
    final seenStateChanged =
        seenCountBeforePrune != persistedSeenUnlockedIds.length;

    final metrics = await _loadMetrics(prefs);

    final grouped = <String, List<AchievementBadgeSnapshot>>{};
    var unlockedCount = 0;

    for (final definition in definitions) {
      final progress = definition.evaluate(metrics);
      final unlockedNow = progress.current >= progress.target;
      final unlocked =
          unlockedNow || persistedUnlockedIds.contains(definition.id);
      if (unlockedNow && persistedUnlockedIds.add(definition.id)) {
        unlockStateChanged = true;
      }

      final displayCurrent = unlocked && !unlockedNow
          ? progress.target
          : progress.current;
      final displayText = unlocked && !unlockedNow
          ? 'Unlocked'
          : progress.label;

      if (unlocked) {
        unlockedCount += 1;
      }

      grouped
          .putIfAbsent(
            definition.categoryKey,
            () => <AchievementBadgeSnapshot>[],
          )
          .add(
            AchievementBadgeSnapshot(
              id: definition.id,
              title: definition.title,
              description: definition.description,
              assetPath: definition.assetPath,
              categoryKey: definition.categoryKey,
              categoryLabel: definition.categoryLabel,
              unlocked: unlocked,
              progressCurrent: displayCurrent,
              progressTarget: progress.target,
              progressText: displayText,
              sortOrder: definition.sortOrder,
            ),
          );
    }

    if (unlockStateChanged) {
      final sortedIds = persistedUnlockedIds.toList(growable: false)..sort();
      await prefs.setStringList(_unlockedBadgeIdsKey, sortedIds);
    }
    if (seenStateChanged) {
      final sortedSeenIds = persistedSeenUnlockedIds.toList(growable: false)
        ..sort();
      await prefs.setStringList(_seenUnlockedBadgeIdsKey, sortedSeenIds);
    }

    final categories =
        grouped.entries
            .map(
              (entry) => AchievementCategorySnapshot(
                key: entry.key,
                label: _categoryLabelFor(entry.key),
                badges: _sortedBadges(entry.value),
              ),
            )
            .toList(growable: false)
          ..sort(
            (left, right) => _categoryIndexFor(
              left.key,
            ).compareTo(_categoryIndexFor(right.key)),
          );

    return AchievementSnapshot(
      categories: categories,
      unlockedCount: unlockedCount,
      totalCount: definitions.length,
    );
  }

  Future<void> recordAnswerAttempt({required bool correct}) async {
    final prefs = await _sharedPreferencesLoader();
    if (correct) {
      final nextCurrent = (prefs.getInt(_comboCurrentKey) ?? 0) + 1;
      final best = math.max(nextCurrent, prefs.getInt(_comboBestKey) ?? 0);
      await prefs.setInt(_comboCurrentKey, nextCurrent);
      await prefs.setInt(_comboBestKey, best);
      return;
    }
    await prefs.setInt(_comboCurrentKey, 0);
  }

  Future<void> recordQuizSession({
    required DateTime startedAt,
    required DateTime endedAt,
  }) async {
    final prefs = await _sharedPreferencesLoader();
    final durationMinutes = endedAt.difference(startedAt).inMinutes;

    if (durationMinutes >= _sessionLongMinutes) {
      await prefs.setInt(
        _longSessionCountKey,
        (prefs.getInt(_longSessionCountKey) ?? 0) + 1,
      );
    }
    if (durationMinutes >= _sessionMarathonMinutes) {
      await prefs.setInt(
        _marathonSessionCountKey,
        (prefs.getInt(_marathonSessionCountKey) ?? 0) + 1,
      );
    }

    final lateNight = _isLateNight(startedAt) || _isLateNight(endedAt);
    if (lateNight) {
      await prefs.setInt(
        _lateNightSessionCountKey,
        (prefs.getInt(_lateNightSessionCountKey) ?? 0) + 1,
      );
    }
  }

  Future<void> recordQuizSetEditedSaved() async {
    final prefs = await _sharedPreferencesLoader();
    await prefs.setInt(
      _editedQuizSetCountKey,
      (prefs.getInt(_editedQuizSetCountKey) ?? 0) + 1,
    );
  }

  Future<void> recordQuizSetRegenerated() async {
    final prefs = await _sharedPreferencesLoader();
    await prefs.setInt(
      _regeneratedQuizSetCountKey,
      (prefs.getInt(_regeneratedQuizSetCountKey) ?? 0) + 1,
    );
  }

  Future<void> recordQuizSetCreated({
    required int selectedQuizTypeCount,
  }) async {
    final prefs = await _sharedPreferencesLoader();
    final nextCreatedTotal = (prefs.getInt(_totalCreatedQuizSetsKey) ?? 0) + 1;
    await prefs.setInt(_totalCreatedQuizSetsKey, nextCreatedTotal);
    if (selectedQuizTypeCount > 1) {
      await prefs.setBool(_multiTypeQuizCreatedKey, true);
    }
  }

  Future<void> recordLockedAppAdded(String packageName) async {
    final normalized = packageName.trim().toLowerCase();
    if (normalized.isEmpty) {
      return;
    }

    final prefs = await _sharedPreferencesLoader();
    final tracked =
        (prefs.getStringList(_everLockedPackagesKey) ?? const <String>[])
            .map((entry) => entry.trim().toLowerCase())
            .where((entry) => entry.isNotEmpty)
            .toSet();

    if (tracked.add(normalized)) {
      final sorted = tracked.toList(growable: false)..sort();
      await prefs.setStringList(_everLockedPackagesKey, sorted);
    }

    final previousMax = prefs.getInt(_maxLockedAppsCountKey) ?? 0;
    if (tracked.length > previousMax) {
      await prefs.setInt(_maxLockedAppsCountKey, tracked.length);
    }
  }

  Future<void> markGuidedSetupCompleted() async {
    final prefs = await _sharedPreferencesLoader();
    await prefs.setBool(_guidedSetupCompletedKey, true);
  }

  Future<List<_AchievementDefinition>> _loadDefinitions() async {
    if (_definitionCache != null) {
      return _definitionCache!;
    }

    final assetPaths = await _assetPathLoader();
    final definitions = _buildDefinitions(assetPaths);
    _definitionCache = definitions;
    return definitions;
  }

  Future<_AchievementMetrics> _loadMetrics(SharedPreferences prefs) async {
    final stats = await _db.getStudyStatsRange(days: _lifetimeStatsDays);
    final typePerformance =
        await QuizPersonalizationService.getPerTypePerformance();
    final lockedApps = await _db.getLockedApps();
    final studyFiles = await _db.getStudyFiles();

    final totalAnswered = stats.fold<int>(
      0,
      (sum, item) => sum + item.questionsAnswered,
    );
    final totalCorrect = stats.fold<int>(
      0,
      (sum, item) => sum + item.questionsCorrect,
    );
    final totalQuizSeconds = stats.fold<int>(
      0,
      (sum, item) => sum + item.quizSecondsSpent,
    );

    final activeDays = stats
        .where(
          (item) => item.questionsAnswered > 0 || item.quizSecondsSpent > 0,
        )
        .length;

    final bestCombo = prefs.getInt(_comboBestKey) ?? 0;
    final editedCount = prefs.getInt(_editedQuizSetCountKey) ?? 0;
    final regeneratedCount = prefs.getInt(_regeneratedQuizSetCountKey) ?? 0;
    final longSessions = prefs.getInt(_longSessionCountKey) ?? 0;
    final marathonSessions = prefs.getInt(_marathonSessionCountKey) ?? 0;
    final lateNightSessions = prefs.getInt(_lateNightSessionCountKey) ?? 0;

    final trackedLockedPackages =
        (prefs.getStringList(_everLockedPackagesKey) ?? const <String>[])
            .map((entry) => entry.trim().toLowerCase())
            .where((entry) => entry.isNotEmpty)
            .toSet();
    final currentlyLockedPackages = <String>{};
    for (final app in lockedApps) {
      final packageName = app.packageName.trim().toLowerCase();
      if (packageName.isNotEmpty) {
        currentlyLockedPackages.add(packageName);
        trackedLockedPackages.add(packageName);
      }
    }
    final sortedTrackedLockedPackages = trackedLockedPackages.toList(
      growable: false,
    )..sort();
    final previousTrackedLockedPackages =
        (prefs.getStringList(_everLockedPackagesKey) ?? const <String>[])
            .map((entry) => entry.trim().toLowerCase())
            .where((entry) => entry.isNotEmpty)
            .toSet();
    if (trackedLockedPackages.length != previousTrackedLockedPackages.length ||
        !trackedLockedPackages.containsAll(previousTrackedLockedPackages)) {
      await prefs.setStringList(
        _everLockedPackagesKey,
        sortedTrackedLockedPackages,
      );
    }

    final observedLockedCount = math.max(
      math.max(currentlyLockedPackages.length, trackedLockedPackages.length),
      prefs.getInt(_maxLockedAppsCountKey) ?? 0,
    );
    final observedQuizSetCount = math.max(
      studyFiles.length,
      prefs.getInt(_maxQuizSetCountKey) ?? 0,
    );

    final previousTotalCreatedQuizSets =
        prefs.getInt(_totalCreatedQuizSetsKey) ?? 0;
    final totalCreatedQuizSets = math.max(
      previousTotalCreatedQuizSets,
      observedQuizSetCount,
    );

    if (observedLockedCount != (prefs.getInt(_maxLockedAppsCountKey) ?? 0)) {
      await prefs.setInt(_maxLockedAppsCountKey, observedLockedCount);
    }
    if (observedQuizSetCount != (prefs.getInt(_maxQuizSetCountKey) ?? 0)) {
      await prefs.setInt(_maxQuizSetCountKey, observedQuizSetCount);
    }
    if (totalCreatedQuizSets != previousTotalCreatedQuizSets) {
      await prefs.setInt(_totalCreatedQuizSetsKey, totalCreatedQuizSets);
    }

    final correctByType = <QuizType, int>{
      for (final item in typePerformance) item.type: item.correct,
    };

    return _AchievementMetrics(
      totalAnswered: totalAnswered,
      totalCorrect: totalCorrect,
      totalWrong: math.max(0, totalAnswered - totalCorrect),
      totalQuizMinutes: (totalQuizSeconds / 60).floor(),
      activeQuizDays: activeDays,
      bestCombo: bestCombo,
      lockedApps: observedLockedCount,
      totalQuizSets: totalCreatedQuizSets,
      editedQuizSetCount: editedCount,
      regeneratedQuizSetCount: regeneratedCount,
      guidedSetupCompleted: prefs.getBool(_guidedSetupCompletedKey) ?? false,
      multiTypeQuizSetCreated: prefs.getBool(_multiTypeQuizCreatedKey) ?? false,
      longSessionCount: longSessions,
      marathonSessionCount: marathonSessions,
      lateNightSessionCount: lateNightSessions,
      correctByType: correctByType,
    );
  }

  List<_AchievementDefinition> _buildDefinitions(List<String> assetPaths) {
    final assets = assetPaths
        .map(_ParsedAsset.tryParse)
        .whereType<_ParsedAsset>()
        .toList(growable: false);

    if (assets.isEmpty) {
      return const <_AchievementDefinition>[];
    }

    final thresholdsByType = <QuizType, Set<int>>{};
    final createdQuizThresholds = <int>{};

    for (final asset in assets) {
      final folderKey = asset.folder.toLowerCase();
      final type = _quizTypeFolderMap[folderKey];
      final milestone = _extractFirstNumber(asset.fileStem);
      if (type != null && milestone != null) {
        thresholdsByType.putIfAbsent(type, () => <int>{}).add(milestone);
      }
      if (folderKey == 'created quiz' &&
          asset.normalizedStem.startsWith('create_') &&
          milestone != null) {
        createdQuizThresholds.add(milestone);
      }
    }

    final allMilestones =
        thresholdsByType.values
            .expand((values) => values)
            .toSet()
            .toList(growable: false)
          ..sort();

    final firstMilestone = allMilestones.isEmpty ? 5 : allMilestones.first;
    final midMilestone = allMilestones.isEmpty
        ? 25
        : allMilestones[allMilestones.length ~/ 2];
    final highMilestone = allMilestones.isEmpty ? 50 : allMilestones.last;
    final heavyBuilderQuizTarget = createdQuizThresholds.isEmpty
        ? 90
        : (createdQuizThresholds.toList(growable: false)..sort()).last;

    final perTypeMilestones = <QuizType, List<int>>{};
    final perTypeMaxMilestones = <QuizType, int>{};
    for (final type in QuizType.values) {
      final milestones =
          thresholdsByType[type]?.toList(growable: false) ?? <int>[];
      final normalized = milestones.toSet().toList(growable: false)..sort();
      final fallbackMilestones = <int>{
        firstMilestone,
        midMilestone,
        highMilestone,
      }.toList(growable: false)..sort();
      final resolved = normalized.isEmpty ? fallbackMilestones : normalized;
      perTypeMilestones[type] = resolved;
      perTypeMaxMilestones[type] = resolved.last;
    }

    final context = _DefinitionContext(
      firstMilestone: firstMilestone,
      midMilestone: midMilestone,
      highMilestone: highMilestone,
      heavyBuilderQuizTarget: heavyBuilderQuizTarget,
      perTypeMilestones: perTypeMilestones,
      perTypeMaxMilestones: perTypeMaxMilestones,
    );

    final definitions = <_AchievementDefinition>[];
    for (final asset in assets) {
      final definition = _definitionForAsset(asset, context);
      if (definition != null) {
        definitions.add(definition);
      }
    }

    definitions.sort((left, right) {
      final byCategory = _categoryIndexFor(
        left.categoryKey,
      ).compareTo(_categoryIndexFor(right.categoryKey));
      if (byCategory != 0) {
        return byCategory;
      }
      final bySort = left.sortOrder.compareTo(right.sortOrder);
      if (bySort != 0) {
        return bySort;
      }
      return left.title.compareTo(right.title);
    });

    return definitions;
  }

  _AchievementDefinition? _definitionForAsset(
    _ParsedAsset asset,
    _DefinitionContext context,
  ) {
    final folder = asset.folder.toLowerCase();
    final title = _titleFromStem(asset.fileStem);
    final categoryLabel = _categoryLabelFor(asset.folder);

    if (folder == 'total quiz answered') {
      final target = _extractFirstNumber(asset.fileStem);
      if (target == null) {
        return null;
      }
      return _buildThresholdDefinition(
        asset: asset,
        title: title,
        description: 'Answer $target total quiz questions.',
        categoryLabel: categoryLabel,
        sortOrder: target,
        target: target,
        unit: 'questions',
        value: (_AchievementMetrics metrics) => metrics.totalAnswered,
      );
    }

    if (folder == 'correct answers') {
      final target = _extractFirstNumber(asset.fileStem);
      if (target == null) {
        return null;
      }
      return _buildThresholdDefinition(
        asset: asset,
        title: title,
        description: 'Reach $target correct answers.',
        categoryLabel: categoryLabel,
        sortOrder: target,
        target: target,
        unit: 'correct',
        value: (_AchievementMetrics metrics) => metrics.totalCorrect,
      );
    }

    if (folder == 'wrong answers') {
      final target = _extractFirstNumber(asset.fileStem);
      if (target == null) {
        return null;
      }
      return _buildThresholdDefinition(
        asset: asset,
        title: title,
        description: 'Reach $target wrong answers.',
        categoryLabel: categoryLabel,
        sortOrder: target,
        target: target,
        unit: 'wrong',
        value: (_AchievementMetrics metrics) => metrics.totalWrong,
      );
    }

    if (folder == 'combos') {
      final target = _extractFirstNumber(asset.fileStem);
      if (target == null) {
        return null;
      }
      return _buildThresholdDefinition(
        asset: asset,
        title: title,
        description: 'Reach a $target-answer no-wrong combo.',
        categoryLabel: categoryLabel,
        sortOrder: target,
        target: target,
        unit: 'combo',
        value: (_AchievementMetrics metrics) => metrics.bestCombo,
      );
    }

    if (folder == 'locked apps') {
      final target = asset.normalizedStem == 'first_locked_app'
          ? 1
          : _extractFirstNumber(asset.fileStem);
      if (target == null) {
        return null;
      }
      return _buildThresholdDefinition(
        asset: asset,
        title: title,
        description: target <= 1
            ? 'Lock your first app.'
            : 'Lock $target apps.',
        categoryLabel: categoryLabel,
        sortOrder: target,
        target: target,
        unit: 'apps',
        value: (_AchievementMetrics metrics) => metrics.lockedApps,
      );
    }

    if (folder == 'created quiz') {
      final normalized = asset.normalizedStem;
      if (normalized.startsWith('create_')) {
        final target = _extractFirstNumber(asset.fileStem);
        if (target == null) {
          return null;
        }
        return _buildThresholdDefinition(
          asset: asset,
          title: title,
          description: 'Create $target total quiz sets.',
          categoryLabel: categoryLabel,
          sortOrder: target,
          target: target,
          unit: 'quiz sets',
          value: (_AchievementMetrics metrics) => metrics.totalQuizSets,
        );
      }
      if (normalized == 'first_quiz_created') {
        return _buildBooleanDefinition(
          asset: asset,
          title: title,
          description: 'Create your first quiz set.',
          categoryLabel: categoryLabel,
          sortOrder: 1,
          condition: (_AchievementMetrics metrics) =>
              metrics.totalQuizSets >= 1,
        );
      }
      if (normalized == 'first_edited_quiz_saved') {
        return _buildBooleanDefinition(
          asset: asset,
          title: title,
          description: 'Save your first edited quiz set.',
          categoryLabel: categoryLabel,
          sortOrder: 2,
          condition: (_AchievementMetrics metrics) =>
              metrics.editedQuizSetCount >= 1,
        );
      }
      if (normalized.contains('regenerated')) {
        return _buildBooleanDefinition(
          asset: asset,
          title: title,
          description: 'Regenerate a quiz set once.',
          categoryLabel: categoryLabel,
          sortOrder: 3,
          condition: (_AchievementMetrics metrics) =>
              metrics.regeneratedQuizSetCount >= 1,
        );
      }
      if (normalized == 'first_time_finishing_the_guide_step') {
        return _buildBooleanDefinition(
          asset: asset,
          title: title,
          description: 'Finish the guided setup flow once.',
          categoryLabel: categoryLabel,
          sortOrder: 4,
          condition: (_AchievementMetrics metrics) =>
              metrics.guidedSetupCompleted,
        );
      }
      if (normalized == 'first_full_quiz_set_with_multiple_quiz_types') {
        return _buildBooleanDefinition(
          asset: asset,
          title: title,
          description: 'Create a quiz set with multiple quiz types.',
          categoryLabel: categoryLabel,
          sortOrder: 5,
          condition: (_AchievementMetrics metrics) =>
              metrics.multiTypeQuizSetCreated,
        );
      }
      if (normalized == 'full_creator_badge_for_heavy_quiz_builder') {
        return _buildChecklistDefinition(
          asset: asset,
          title: title,
          description:
              'Complete all creator milestones for quiz building mastery.',
          categoryLabel: categoryLabel,
          sortOrder: context.heavyBuilderQuizTarget + 100,
          checks: (_AchievementMetrics metrics) => <bool>[
            metrics.totalQuizSets >= context.heavyBuilderQuizTarget,
            metrics.editedQuizSetCount >= 1,
            metrics.regeneratedQuizSetCount >= 1,
            metrics.multiTypeQuizSetCreated,
            metrics.guidedSetupCompleted,
          ],
          label: 'creator requirements',
        );
      }
      return null;
    }

    if (folder == 'time on quiz') {
      final normalized = asset.normalizedStem;
      if (normalized.contains('minutes_on_quiz')) {
        final targetMinutes = _extractFirstNumber(asset.fileStem);
        if (targetMinutes == null) {
          return null;
        }
        return _buildThresholdDefinition(
          asset: asset,
          title: title,
          description: 'Spend ${_formatMinutes(targetMinutes)} on quiz time.',
          categoryLabel: categoryLabel,
          sortOrder: targetMinutes,
          target: targetMinutes,
          unit: 'minutes',
          value: (_AchievementMetrics metrics) => metrics.totalQuizMinutes,
          customLabel: _formatDurationProgress,
        );
      }
      if (normalized.contains('hour_on_quiz') ||
          normalized.contains('hours_on_quiz')) {
        final hours = _extractFirstNumber(asset.fileStem);
        if (hours == null) {
          return null;
        }
        final targetMinutes = hours * 60;
        return _buildThresholdDefinition(
          asset: asset,
          title: title,
          description: 'Spend ${_formatMinutes(targetMinutes)} on quiz time.',
          categoryLabel: categoryLabel,
          sortOrder: targetMinutes,
          target: targetMinutes,
          unit: 'minutes',
          value: (_AchievementMetrics metrics) => metrics.totalQuizMinutes,
          customLabel: _formatDurationProgress,
        );
      }
      if (normalized.contains('days_on_quiz')) {
        final days = _extractFirstNumber(asset.fileStem);
        if (days == null) {
          return null;
        }
        return _buildThresholdDefinition(
          asset: asset,
          title: title,
          description: 'Study on $days different days.',
          categoryLabel: categoryLabel,
          sortOrder: days,
          target: days,
          unit: 'days',
          value: (_AchievementMetrics metrics) => metrics.activeQuizDays,
        );
      }
      if (normalized == 'first_long_session_badge') {
        return _buildBooleanDefinition(
          asset: asset,
          title: title,
          description: 'Complete one quiz session of at least 30 minutes.',
          categoryLabel: categoryLabel,
          sortOrder: 1000,
          condition: (_AchievementMetrics metrics) =>
              metrics.longSessionCount >= 1,
        );
      }
      if (normalized == 'late_night_study_badge') {
        return _buildBooleanDefinition(
          asset: asset,
          title: title,
          description: 'Complete a quiz session during late-night hours.',
          categoryLabel: categoryLabel,
          sortOrder: 1001,
          condition: (_AchievementMetrics metrics) =>
              metrics.lateNightSessionCount >= 1,
        );
      }
      if (normalized == 'marathon_study_badge') {
        return _buildBooleanDefinition(
          asset: asset,
          title: title,
          description: 'Complete one quiz session of at least 2 hours.',
          categoryLabel: categoryLabel,
          sortOrder: 1002,
          condition: (_AchievementMetrics metrics) =>
              metrics.marathonSessionCount >= 1,
        );
      }
      return null;
    }

    final quizType = _quizTypeFolderMap[folder];
    if (quizType != null) {
      final target = _extractFirstNumber(asset.fileStem);
      if (target == null) {
        return null;
      }
      return _buildThresholdDefinition(
        asset: asset,
        title: title,
        description:
            'Answer $target ${_quizTypeDisplayLabel(quizType)} questions correctly.',
        categoryLabel: categoryLabel,
        sortOrder: target,
        target: target,
        unit: 'correct',
        value: (_AchievementMetrics metrics) =>
            metrics.correctByType[quizType] ?? 0,
      );
    }

    if (folder == 'milestone and mastery') {
      final normalized = asset.normalizedStem;
      if (normalized == 'all_evaluation_milestones_completed') {
        return _buildTypeAllMilestonesDefinition(
          asset: asset,
          title: title,
          description: 'Complete all Evaluation milestone badges.',
          categoryLabel: categoryLabel,
          sortOrder: 10,
          quizType: QuizType.evaluation,
          context: context,
        );
      }
      if (normalized == 'all_flashcard_milestones_completed') {
        return _buildTypeAllMilestonesDefinition(
          asset: asset,
          title: title,
          description: 'Complete all Flashcard milestone badges.',
          categoryLabel: categoryLabel,
          sortOrder: 11,
          quizType: QuizType.flashcard,
          context: context,
        );
      }
      if (normalized == 'all_identification_milestones_completed') {
        return _buildTypeAllMilestonesDefinition(
          asset: asset,
          title: title,
          description: 'Complete all Identification milestone badges.',
          categoryLabel: categoryLabel,
          sortOrder: 12,
          quizType: QuizType.identification,
          context: context,
        );
      }
      if (normalized == 'all_multiple_response_milestones_completed') {
        return _buildTypeAllMilestonesDefinition(
          asset: asset,
          title: title,
          description: 'Complete all Multiple Response milestone badges.',
          categoryLabel: categoryLabel,
          sortOrder: 13,
          quizType: QuizType.multipleResponse,
          context: context,
        );
      }
      if (normalized == 'all_true_or_false_milestones_completed') {
        return _buildTypeAllMilestonesDefinition(
          asset: asset,
          title: title,
          description: 'Complete all True or False milestone badges.',
          categoryLabel: categoryLabel,
          sortOrder: 14,
          quizType: QuizType.trueFalse,
          context: context,
        );
      }
      if (normalized == 'all_quiz_types_first_milestone_completed') {
        return _buildAllTypesMilestoneDefinition(
          asset: asset,
          title: title,
          description:
              'Reach at least ${context.firstMilestone} correct answers in every quiz type.',
          categoryLabel: categoryLabel,
          sortOrder: 20,
          threshold: context.firstMilestone,
        );
      }
      if (normalized == 'all_quiz_types_mid_milestone_completed') {
        return _buildAllTypesMilestoneDefinition(
          asset: asset,
          title: title,
          description:
              'Reach at least ${context.midMilestone} correct answers in every quiz type.',
          categoryLabel: categoryLabel,
          sortOrder: 21,
          threshold: context.midMilestone,
        );
      }
      if (normalized == 'all_quiz_types_high_milestone_completed') {
        return _buildAllTypesMilestoneDefinition(
          asset: asset,
          title: title,
          description:
              'Reach at least ${context.highMilestone} correct answers in every quiz type.',
          categoryLabel: categoryLabel,
          sortOrder: 22,
          threshold: context.highMilestone,
        );
      }
      if (normalized == 'full_quiz_type_mastery_completed') {
        return _AchievementDefinition(
          id: asset.id,
          title: title,
          description: 'Complete all major milestone-and-mastery achievements.',
          assetPath: asset.path,
          categoryKey: asset.folder,
          categoryLabel: categoryLabel,
          sortOrder: 30,
          evaluate: (_AchievementMetrics metrics) {
            final checks = <bool>[
              _hasCompletedAllTypeMilestones(
                metrics: metrics,
                context: context,
                quizType: QuizType.evaluation,
              ),
              _hasCompletedAllTypeMilestones(
                metrics: metrics,
                context: context,
                quizType: QuizType.flashcard,
              ),
              _hasCompletedAllTypeMilestones(
                metrics: metrics,
                context: context,
                quizType: QuizType.identification,
              ),
              _hasCompletedAllTypeMilestones(
                metrics: metrics,
                context: context,
                quizType: QuizType.multipleResponse,
              ),
              _hasCompletedAllTypeMilestones(
                metrics: metrics,
                context: context,
                quizType: QuizType.trueFalse,
              ),
              _hasReachedAllTypesThreshold(
                metrics: metrics,
                threshold: context.firstMilestone,
              ),
              _hasReachedAllTypesThreshold(
                metrics: metrics,
                threshold: context.midMilestone,
              ),
              _hasReachedAllTypesThreshold(
                metrics: metrics,
                threshold: context.highMilestone,
              ),
            ];
            final checksDone = checks.where((check) => check).length;
            return _AchievementProgress(
              current: checksDone,
              target: checks.length,
              label: '$checksDone/${checks.length} mastery checks',
            );
          },
        );
      }
      return null;
    }

    return null;
  }

  _AchievementDefinition _buildThresholdDefinition({
    required _ParsedAsset asset,
    required String title,
    required String description,
    required String categoryLabel,
    required int sortOrder,
    required int target,
    required String unit,
    required int Function(_AchievementMetrics metrics) value,
    String Function(int current, int target)? customLabel,
  }) {
    return _AchievementDefinition(
      id: asset.id,
      title: title,
      description: description,
      assetPath: asset.path,
      categoryKey: asset.folder,
      categoryLabel: categoryLabel,
      sortOrder: sortOrder,
      evaluate: (_AchievementMetrics metrics) {
        final current = math.max(0, value(metrics));
        final safeTarget = math.max(1, target);
        return _AchievementProgress(
          current: current,
          target: safeTarget,
          label: customLabel != null
              ? customLabel(current, safeTarget)
              : '$current/$safeTarget $unit',
        );
      },
    );
  }

  _AchievementDefinition _buildBooleanDefinition({
    required _ParsedAsset asset,
    required String title,
    required String description,
    required String categoryLabel,
    required int sortOrder,
    required bool Function(_AchievementMetrics metrics) condition,
  }) {
    return _AchievementDefinition(
      id: asset.id,
      title: title,
      description: description,
      assetPath: asset.path,
      categoryKey: asset.folder,
      categoryLabel: categoryLabel,
      sortOrder: sortOrder,
      evaluate: (_AchievementMetrics metrics) {
        final complete = condition(metrics);
        return _AchievementProgress(
          current: complete ? 1 : 0,
          target: 1,
          label: complete ? 'Complete' : 'Not yet',
        );
      },
    );
  }

  _AchievementDefinition _buildChecklistDefinition({
    required _ParsedAsset asset,
    required String title,
    required String description,
    required String categoryLabel,
    required int sortOrder,
    required List<bool> Function(_AchievementMetrics metrics) checks,
    required String label,
  }) {
    return _AchievementDefinition(
      id: asset.id,
      title: title,
      description: description,
      assetPath: asset.path,
      categoryKey: asset.folder,
      categoryLabel: categoryLabel,
      sortOrder: sortOrder,
      evaluate: (_AchievementMetrics metrics) {
        final values = checks(metrics);
        final done = values.where((value) => value).length;
        final target = math.max(1, values.length);
        return _AchievementProgress(
          current: done,
          target: target,
          label: '$done/$target $label',
        );
      },
    );
  }

  _AchievementDefinition _buildTypeAllMilestonesDefinition({
    required _ParsedAsset asset,
    required String title,
    required String description,
    required String categoryLabel,
    required int sortOrder,
    required QuizType quizType,
    required _DefinitionContext context,
  }) {
    final milestones = context.perTypeMilestones[quizType] ?? <int>[];
    final target = milestones.isEmpty ? 1 : milestones.length;

    return _AchievementDefinition(
      id: asset.id,
      title: title,
      description: description,
      assetPath: asset.path,
      categoryKey: asset.folder,
      categoryLabel: categoryLabel,
      sortOrder: sortOrder,
      evaluate: (_AchievementMetrics metrics) {
        final completed = _countCompletedTypeMilestones(
          metrics: metrics,
          context: context,
          quizType: quizType,
        );
        return _AchievementProgress(
          current: completed,
          target: target,
          label: '$completed/$target milestones',
        );
      },
    );
  }

  _AchievementDefinition _buildAllTypesMilestoneDefinition({
    required _ParsedAsset asset,
    required String title,
    required String description,
    required String categoryLabel,
    required int sortOrder,
    required int threshold,
  }) {
    return _AchievementDefinition(
      id: asset.id,
      title: title,
      description: description,
      assetPath: asset.path,
      categoryKey: asset.folder,
      categoryLabel: categoryLabel,
      sortOrder: sortOrder,
      evaluate: (_AchievementMetrics metrics) {
        final completedTypes = QuizType.values
            .where((type) => (metrics.correctByType[type] ?? 0) >= threshold)
            .length;
        final totalTypes = QuizType.values.length;
        return _AchievementProgress(
          current: completedTypes,
          target: totalTypes,
          label: '$completedTypes/$totalTypes types at $threshold+',
        );
      },
    );
  }

  static int _countCompletedTypeMilestones({
    required _AchievementMetrics metrics,
    required _DefinitionContext context,
    required QuizType quizType,
  }) {
    final milestones = context.perTypeMilestones[quizType] ?? <int>[];
    if (milestones.isEmpty) {
      final threshold =
          context.perTypeMaxMilestones[quizType] ?? context.highMilestone;
      final correct = metrics.correctByType[quizType] ?? 0;
      return correct >= threshold ? 1 : 0;
    }

    final correct = metrics.correctByType[quizType] ?? 0;
    return milestones.where((milestone) => correct >= milestone).length;
  }

  static bool _hasCompletedAllTypeMilestones({
    required _AchievementMetrics metrics,
    required _DefinitionContext context,
    required QuizType quizType,
  }) {
    final milestones = context.perTypeMilestones[quizType] ?? <int>[];
    if (milestones.isEmpty) {
      final threshold =
          context.perTypeMaxMilestones[quizType] ?? context.highMilestone;
      return (metrics.correctByType[quizType] ?? 0) >= threshold;
    }
    return _countCompletedTypeMilestones(
          metrics: metrics,
          context: context,
          quizType: quizType,
        ) >=
        milestones.length;
  }

  static bool _hasReachedAllTypesThreshold({
    required _AchievementMetrics metrics,
    required int threshold,
  }) {
    return QuizType.values.every(
      (type) => (metrics.correctByType[type] ?? 0) >= threshold,
    );
  }

  static Future<List<String>> _defaultAchievementAssetLoader() async {
    // Prefer Flutter's manifest API so badge discovery works across
    // SDK versions where AssetManifest.json is not produced.
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final paths = _collectAchievementAssetPaths(manifest.listAssets());
      if (paths.isNotEmpty) {
        return paths;
      }
    } catch (_) {
      // Fall back to legacy JSON manifest loading below.
    }

    try {
      final manifest = await rootBundle.loadString('AssetManifest.json');
      final decoded = jsonDecode(manifest);
      if (decoded is Map) {
        return _collectAchievementAssetPaths(decoded.keys.whereType<String>());
      }
    } catch (_) {
      return const <String>[];
    }

    return const <String>[];
  }

  static List<String> _collectAchievementAssetPaths(Iterable<String> rawPaths) {
    final paths =
        rawPaths
            .map((path) => path.replaceAll('\\', '/').trim())
            .where((path) => path.isNotEmpty)
            .where(_isAchievementAssetPath)
            .toSet()
            .toList(growable: false)
          ..sort();
    return paths;
  }

  static bool _isAchievementAssetPath(String path) {
    if (!path.toLowerCase().endsWith('.png')) {
      return false;
    }

    final folder = path.split('/').first.toLowerCase();
    return _categoryFolderOrder.any(
      (category) => category.toLowerCase() == folder,
    );
  }

  static List<AchievementBadgeSnapshot> _sortedBadges(
    List<AchievementBadgeSnapshot> badges,
  ) {
    final sorted = List<AchievementBadgeSnapshot>.from(badges)
      ..sort((left, right) {
        final bySort = left.sortOrder.compareTo(right.sortOrder);
        if (bySort != 0) {
          return bySort;
        }
        return left.title.compareTo(right.title);
      });
    return sorted;
  }

  static int _categoryIndexFor(String categoryKey) {
    final index = _categoryFolderOrder.indexOf(categoryKey);
    return index < 0 ? 999 : index;
  }

  static String _categoryLabelFor(String categoryKey) {
    return _categoryLabelOverrides[categoryKey] ?? _titleCase(categoryKey);
  }

  static int? _extractFirstNumber(String input) {
    final match = RegExp(r'(\d+)').firstMatch(input);
    if (match == null) {
      return null;
    }
    return int.tryParse(match.group(1)!);
  }

  static String _titleFromStem(String stem) {
    final cleaned = stem
        .replaceAll(')', ' ')
        .replaceAll('_', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return _titleCase(cleaned);
  }

  static String _titleCase(String value) {
    if (value.trim().isEmpty) {
      return value;
    }
    return value
        .split(' ')
        .where((part) => part.trim().isNotEmpty)
        .map((part) {
          final lower = part.toLowerCase();
          if (lower.length <= 1) {
            return lower.toUpperCase();
          }
          return '${lower[0].toUpperCase()}${lower.substring(1)}';
        })
        .join(' ');
  }

  static String _quizTypeDisplayLabel(QuizType type) {
    switch (type) {
      case QuizType.multipleChoice:
        return 'Multiple Choice';
      case QuizType.fillInTheBlanks:
        return 'Fill in the Blanks';
      case QuizType.trueFalse:
        return 'True or False';
      case QuizType.identification:
        return 'Identification';
      case QuizType.evaluation:
        return 'Evaluation';
      case QuizType.flashcard:
        return 'Flashcard';
      case QuizType.matching:
        return 'Matching';
      case QuizType.multipleResponse:
        return 'Multiple Response';
    }
  }

  static String _formatDurationProgress(int current, int target) {
    return '${_formatMinutes(current)}/${_formatMinutes(target)}';
  }

  static String _formatMinutes(int minutes) {
    final safeMinutes = math.max(0, minutes);
    if (safeMinutes < 60) {
      return '${safeMinutes}m';
    }
    final hours = safeMinutes ~/ 60;
    final remainder = safeMinutes % 60;
    if (remainder == 0) {
      return '${hours}h';
    }
    return '${hours}h ${remainder}m';
  }

  static bool _isLateNight(DateTime dateTime) {
    final hour = dateTime.hour;
    return hour >= 22 || hour <= 4;
  }

  static Set<String> _normalizedBadgeIdSet(List<String>? values) {
    return (values ?? const <String>[])
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .toSet();
  }

  static Set<String> _unlockedBadgeIdsFromSnapshot(
    AchievementSnapshot snapshot,
  ) {
    return snapshot.categories
        .expand((category) => category.badges)
        .where((badge) => badge.unlocked)
        .map((badge) => badge.id)
        .toSet();
  }
}

class _AchievementDefinition {
  const _AchievementDefinition({
    required this.id,
    required this.title,
    required this.description,
    required this.assetPath,
    required this.categoryKey,
    required this.categoryLabel,
    required this.sortOrder,
    required this.evaluate,
  });

  final String id;
  final String title;
  final String description;
  final String assetPath;
  final String categoryKey;
  final String categoryLabel;
  final int sortOrder;
  final _AchievementProgress Function(_AchievementMetrics metrics) evaluate;
}

class _AchievementProgress {
  const _AchievementProgress({
    required this.current,
    required this.target,
    required this.label,
  });

  final int current;
  final int target;
  final String label;
}

class _AchievementMetrics {
  const _AchievementMetrics({
    required this.totalAnswered,
    required this.totalCorrect,
    required this.totalWrong,
    required this.totalQuizMinutes,
    required this.activeQuizDays,
    required this.bestCombo,
    required this.lockedApps,
    required this.totalQuizSets,
    required this.editedQuizSetCount,
    required this.regeneratedQuizSetCount,
    required this.guidedSetupCompleted,
    required this.multiTypeQuizSetCreated,
    required this.longSessionCount,
    required this.marathonSessionCount,
    required this.lateNightSessionCount,
    required this.correctByType,
  });

  final int totalAnswered;
  final int totalCorrect;
  final int totalWrong;
  final int totalQuizMinutes;
  final int activeQuizDays;
  final int bestCombo;
  final int lockedApps;
  final int totalQuizSets;
  final int editedQuizSetCount;
  final int regeneratedQuizSetCount;
  final bool guidedSetupCompleted;
  final bool multiTypeQuizSetCreated;
  final int longSessionCount;
  final int marathonSessionCount;
  final int lateNightSessionCount;
  final Map<QuizType, int> correctByType;
}

class _DefinitionContext {
  const _DefinitionContext({
    required this.firstMilestone,
    required this.midMilestone,
    required this.highMilestone,
    required this.heavyBuilderQuizTarget,
    required this.perTypeMilestones,
    required this.perTypeMaxMilestones,
  });

  final int firstMilestone;
  final int midMilestone;
  final int highMilestone;
  final int heavyBuilderQuizTarget;
  final Map<QuizType, List<int>> perTypeMilestones;
  final Map<QuizType, int> perTypeMaxMilestones;
}

class _ParsedAsset {
  const _ParsedAsset({
    required this.path,
    required this.folder,
    required this.fileStem,
    required this.normalizedStem,
    required this.id,
  });

  final String path;
  final String folder;
  final String fileStem;
  final String normalizedStem;
  final String id;

  static _ParsedAsset? tryParse(String path) {
    final parts = path.split('/');
    if (parts.length < 2) {
      return null;
    }

    final folder = parts.first.trim();
    final fileName = parts.last.trim();
    if (folder.isEmpty || fileName.isEmpty) {
      return null;
    }
    if (!fileName.toLowerCase().endsWith('.png')) {
      return null;
    }

    final stem = fileName.substring(0, fileName.length - 4);
    final normalizedStem = stem
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');

    final idFolder = folder
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');

    final id = '${idFolder}_$normalizedStem';

    return _ParsedAsset(
      path: path,
      folder: folder,
      fileStem: stem,
      normalizedStem: normalizedStem,
      id: id,
    );
  }
}
