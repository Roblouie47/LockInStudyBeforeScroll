import 'dart:math';

import '../models/models.dart';

class CommunityLeaderboardEntry {
  const CommunityLeaderboardEntry({
    required this.displayName,
    required this.lockInHours,
    required this.streakDays,
    required this.isYou,
  });

  final String displayName;
  final double lockInHours;
  final int streakDays;
  final bool isYou;
}

class CommunitySnapshot {
  const CommunitySnapshot({
    required this.activeUsersNow,
    required this.totalUsers,
    required this.yourRank,
    required this.yourEntry,
    required this.topEntries,
    required this.isEstimated,
  });

  final int activeUsersNow;
  final int totalUsers;
  final int yourRank;
  final CommunityLeaderboardEntry yourEntry;
  final List<CommunityLeaderboardEntry> topEntries;
  final bool isEstimated;
}

class CommunityLeaderboardService {
  CommunityLeaderboardService._();

  static CommunitySnapshot buildSnapshot({
    required StudyStatModel? today,
    required List<StudyStatModel> weekly,
  }) {
    final yourHours = _computeWeeklyHours(weekly);
    final yourStreak = _computeStreak(today, weekly);

    final now = DateTime.now();
    final seed = now.year * 1000000 + now.month * 10000 + now.day * 100 + now.hour;
    final random = Random(seed);

    final peers = List<CommunityLeaderboardEntry>.generate(79, (index) {
      final base = 0.4 + random.nextDouble() * 26.0;
      final streak = 1 + random.nextInt(45);
      return CommunityLeaderboardEntry(
        displayName: 'Learner ${index + 1}',
        lockInHours: double.parse(base.toStringAsFixed(1)),
        streakDays: streak,
        isYou: false,
      );
    });

    final yourEntry = CommunityLeaderboardEntry(
      displayName: 'You',
      lockInHours: yourHours,
      streakDays: yourStreak,
      isYou: true,
    );

    final combined = <CommunityLeaderboardEntry>[...peers, yourEntry]
      ..sort((a, b) {
        final byHours = b.lockInHours.compareTo(a.lockInHours);
        if (byHours != 0) {
          return byHours;
        }
        return b.streakDays.compareTo(a.streakDays);
      });

    final yourRank = combined.indexWhere((entry) => entry.isYou) + 1;
    final peakBoost = now.hour >= 19 && now.hour <= 23
        ? 35
        : now.hour >= 8 && now.hour <= 17
            ? 20
            : 10;
    final activeUsersNow = (22 + peakBoost + random.nextInt(14)).clamp(1, combined.length);

    return CommunitySnapshot(
      activeUsersNow: activeUsersNow,
      totalUsers: combined.length,
      yourRank: yourRank,
      yourEntry: yourEntry,
      topEntries: combined.take(10).toList(growable: false),
      isEstimated: true,
    );
  }

  static double _computeWeeklyHours(List<StudyStatModel> weekly) {
    final seconds = weekly.fold<double>(
      0,
      (sum, item) => sum + item.distractionSecondsPrevented,
    );
    return double.parse((seconds / 3600.0).toStringAsFixed(1));
  }

  static int _computeStreak(StudyStatModel? today, List<StudyStatModel> weekly) {
    if (today != null && today.streak > 0) {
      return today.streak;
    }
    final maxStreak = weekly.fold<int>(0, (maxValue, item) {
      if (item.streak > maxValue) {
        return item.streak;
      }
      return maxValue;
    });
    return maxStreak;
  }
}
