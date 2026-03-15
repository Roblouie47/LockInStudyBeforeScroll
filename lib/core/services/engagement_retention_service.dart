import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../models/quiz_type.dart';
import 'quiz_personalization_service.dart';

class AchievementBadge {
  const AchievementBadge({
    required this.id,
    required this.title,
    required this.unlocked,
  });

  final String id;
  final String title;
  final bool unlocked;
}

class EngagementRetentionService {
  static const _freezeTokensKey = 'engagement_freeze_tokens_v1';
  static const _freezeUsedCountKey = 'engagement_freeze_used_v1';
  static const _remindersEnabledKey = 'engagement_reminders_enabled_v1';
  static const _reminderHourKey = 'engagement_reminder_hour_v1';
  static const _lifetimeQuestionsKey = 'engagement_lifetime_questions_v1';
  static const _lifetimeCorrectKey = 'engagement_lifetime_correct_v1';
  static const _lastSyncedDateKey = 'engagement_last_synced_day_v1';
  static const _unlockedAchievementsKey = 'engagement_unlocked_achievements_v1';

  static Future<void> initializeDefaults() async {
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey(_freezeTokensKey)) {
      await prefs.setInt(_freezeTokensKey, 2);
    }
    if (!prefs.containsKey(_remindersEnabledKey)) {
      await prefs.setBool(_remindersEnabledKey, true);
    }
    if (!prefs.containsKey(_reminderHourKey)) {
      await prefs.setInt(_reminderHourKey, 20);
    }
  }

  static Future<int> getFreezeTokens() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_freezeTokensKey) ?? 2;
  }

  static Future<bool> useStreakFreeze() async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getInt(_freezeTokensKey) ?? 2;
    if (current <= 0) {
      return false;
    }

    await prefs.setInt(_freezeTokensKey, current - 1);
    final used = prefs.getInt(_freezeUsedCountKey) ?? 0;
    await prefs.setInt(_freezeUsedCountKey, used + 1);
    return true;
  }

  static Future<void> addFreezeTokens(int amount) async {
    if (amount <= 0) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getInt(_freezeTokensKey) ?? 2;
    await prefs.setInt(_freezeTokensKey, current + amount);
  }

  static Future<bool> remindersEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_remindersEnabledKey) ?? true;
  }

  static Future<void> setRemindersEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_remindersEnabledKey, value);
  }

  static Future<int> reminderHour() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_reminderHourKey) ?? 20;
  }

  static Future<void> setReminderHour(int value) async {
    final hour = value.clamp(0, 23);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_reminderHourKey, hour);
  }

  static Future<void> syncLifetimeProgress(StudyStatModel? today) async {
    if (today == null) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final lastSynced = prefs.getString(_lastSyncedDateKey);
    if (lastSynced == today.dateKey) {
      return;
    }

    final lifetimeQuestions = prefs.getInt(_lifetimeQuestionsKey) ?? 0;
    final lifetimeCorrect = prefs.getInt(_lifetimeCorrectKey) ?? 0;

    await prefs.setInt(_lifetimeQuestionsKey, lifetimeQuestions + today.questionsAnswered);
    await prefs.setInt(_lifetimeCorrectKey, lifetimeCorrect + today.questionsCorrect);
    await prefs.setString(_lastSyncedDateKey, today.dateKey);
  }

  static Future<String> buildWeeklyPerformanceReport({
    required List<StudyStatModel> weekly,
    required List<QuizTypePerformance> typePerformance,
    required List<WeakTopicPerformance> weakTopics,
  }) async {
    final totalQuestions = weekly.fold<int>(0, (sum, item) => sum + item.questionsAnswered);
    final totalCorrect = weekly.fold<int>(0, (sum, item) => sum + item.questionsCorrect);
    final accuracy = totalQuestions == 0 ? 0 : (totalCorrect / totalQuestions) * 100;
    final streak = weekly.fold<int>(0, (maxValue, item) => item.streak > maxValue ? item.streak : maxValue);

    final strongest = typePerformance
        .where((item) => item.attempts > 0)
        .toList()
      ..sort((a, b) => b.accuracy.compareTo(a.accuracy));

    final topType = strongest.isEmpty ? 'N/A' : strongest.first.type.label;
    final weakLabel = weakTopics.isEmpty ? 'none detected' : weakTopics.first.topic;

    return 'Weekly report: $totalQuestions questions, ${accuracy.toStringAsFixed(1)}% accuracy, '
        'best streak $streak days, strongest type $topType, weakest topic $weakLabel.';
  }

  static String smartNudge({
    required StudyStatModel? today,
    required int freezeTokens,
    required List<WeakTopicPerformance> weakTopics,
    required bool remindersEnabled,
    required int reminderHour,
  }) {
    if (today == null || today.questionsAnswered == 0) {
      final weak = weakTopics.isNotEmpty ? weakTopics.first.topic : 'your weakest topic';
      return 'Quick win: answer 3 questions on $weak now. '
          'You still have $freezeTokens streak freeze token(s). '
          '${remindersEnabled ? 'Reminder set for $reminderHour:00.' : 'Reminders are currently off.'}';
    }

    if (today.questionsCorrect < today.questionsAnswered / 2) {
      return 'Accuracy dipped today. Switch to easier difficulty and spaced repetition for recovery.';
    }

    if (weakTopics.isNotEmpty) {
      return 'Momentum is good. Attack weak topic "${weakTopics.first.topic}" for a fast improvement boost.';
    }

    return 'Great consistency today. Push one extra round to lock in the streak.';
  }

  static Future<List<AchievementBadge>> computeAchievements({
    required StudyStatModel? today,
    required List<StudyStatModel> weekly,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final unlocked = _readUnlocked(prefs);

    final lifetimeQuestions = prefs.getInt(_lifetimeQuestionsKey) ?? 0;
    final lifetimeCorrect = prefs.getInt(_lifetimeCorrectKey) ?? 0;
    final freezeUsed = prefs.getInt(_freezeUsedCountKey) ?? 0;

    final streak = weekly.fold<int>(0, (maxValue, item) => item.streak > maxValue ? item.streak : maxValue);
    final todayCorrect = today?.questionsCorrect ?? 0;
    final weeklyQuestions = weekly.fold<int>(0, (sum, item) => sum + item.questionsAnswered);

    final checks = <String, bool>{
      'first_focus_day': (today?.questionsAnswered ?? 0) >= 5,
      'streak_7': streak >= 7,
      'streak_21': streak >= 21,
      'century_solver': lifetimeQuestions >= 100,
      'accuracy_guardian': lifetimeCorrect >= 200,
      'weekly_warrior': weeklyQuestions >= 60,
      'safety_net': freezeUsed > 0,
      'perfect_10': todayCorrect >= 10,
    };

    var updated = false;
    for (final entry in checks.entries) {
      if (entry.value && !unlocked.contains(entry.key)) {
        unlocked.add(entry.key);
        updated = true;
      }
    }
    if (updated) {
      await prefs.setString(_unlockedAchievementsKey, jsonEncode(unlocked.toList(growable: false)));
    }

    return [
      AchievementBadge(id: 'first_focus_day', title: 'First Focus Day', unlocked: unlocked.contains('first_focus_day')),
      AchievementBadge(id: 'streak_7', title: '7-Day Streak', unlocked: unlocked.contains('streak_7')),
      AchievementBadge(id: 'streak_21', title: '21-Day Streak', unlocked: unlocked.contains('streak_21')),
      AchievementBadge(id: 'century_solver', title: '100 Questions Solved', unlocked: unlocked.contains('century_solver')),
      AchievementBadge(id: 'accuracy_guardian', title: '200 Correct Answers', unlocked: unlocked.contains('accuracy_guardian')),
      AchievementBadge(id: 'weekly_warrior', title: 'Weekly Warrior', unlocked: unlocked.contains('weekly_warrior')),
      AchievementBadge(id: 'safety_net', title: 'Streak Saved', unlocked: unlocked.contains('safety_net')),
      AchievementBadge(id: 'perfect_10', title: 'Perfect 10 Today', unlocked: unlocked.contains('perfect_10')),
    ];
  }

  static Set<String> _readUnlocked(SharedPreferences prefs) {
    final raw = prefs.getString(_unlockedAchievementsKey);
    if (raw == null || raw.trim().isEmpty) {
      return <String>{};
    }
    try {
      final list = (jsonDecode(raw) as List).cast<String>();
      return list.toSet();
    } catch (_) {
      return <String>{};
    }
  }
}
