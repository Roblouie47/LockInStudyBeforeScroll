import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

@immutable
class AnnualFocusStreakSnapshot {
  const AnnualFocusStreakSnapshot({
    required this.streak,
    required this.lastIncrementAt,
    this.didIncrement = false,
  });

  final int streak;
  final DateTime? lastIncrementAt;
  final bool didIncrement;

  AnnualFocusStreakSnapshot copyWith({
    int? streak,
    DateTime? lastIncrementAt,
    bool? didIncrement,
  }) {
    return AnnualFocusStreakSnapshot(
      streak: streak ?? this.streak,
      lastIncrementAt: lastIncrementAt ?? this.lastIncrementAt,
      didIncrement: didIncrement ?? this.didIncrement,
    );
  }
}

class AnnualFocusStreakService {
  AnnualFocusStreakService._();

  static const Duration incrementInterval = Duration(hours: 24);
  static const String _streakKey = 'annual_focus_streak_v1';
  static const String _lastIncrementAtKey =
      'annual_focus_last_increment_at_ms_v1';

  static Future<AnnualFocusStreakSnapshot>? _inFlightSync;

  static Future<AnnualFocusStreakSnapshot> getSnapshot() async {
    final inFlight = _inFlightSync;
    if (inFlight != null) {
      return inFlight;
    }
    final prefs = await SharedPreferences.getInstance();
    return _readSnapshot(prefs);
  }

  static Future<AnnualFocusStreakSnapshot> syncOnAppOpen({
    DateTime? now,
  }) {
    final inFlight = _inFlightSync;
    if (inFlight != null) {
      return inFlight;
    }
    final operation = _performSync(now: now);
    _inFlightSync = operation;
    return operation.whenComplete(() {
      if (identical(_inFlightSync, operation)) {
        _inFlightSync = null;
      }
    });
  }

  static Future<AnnualFocusStreakSnapshot> _performSync({
    DateTime? now,
  }) async {
    final effectiveNow = (now ?? DateTime.now()).toUtc();
    final prefs = await SharedPreferences.getInstance();
    final snapshot = _readSnapshot(prefs);
    final lastIncrementAt = snapshot.lastIncrementAt?.toUtc();

    if (lastIncrementAt == null) {
      final seededStreak = snapshot.streak > 0 ? snapshot.streak : 1;
      final seeded = snapshot.copyWith(
        streak: seededStreak,
        lastIncrementAt: effectiveNow,
        didIncrement: snapshot.streak <= 0,
      );
      await _persistSnapshot(prefs, seeded);
      return seeded;
    }

    if (lastIncrementAt.isAfter(effectiveNow)) {
      final corrected = snapshot.copyWith(
        lastIncrementAt: effectiveNow,
        didIncrement: false,
      );
      await _persistSnapshot(prefs, corrected);
      return corrected;
    }

    if (effectiveNow.difference(lastIncrementAt) < incrementInterval) {
      return snapshot.copyWith(didIncrement: false);
    }

    final updated = snapshot.copyWith(
      streak: snapshot.streak + 1,
      lastIncrementAt: effectiveNow,
      didIncrement: true,
    );
    await _persistSnapshot(prefs, updated);
    return updated;
  }

  static AnnualFocusStreakSnapshot _readSnapshot(SharedPreferences prefs) {
    final streak = prefs.getInt(_streakKey) ?? 0;
    final lastIncrementAtMs = prefs.getInt(_lastIncrementAtKey);
    return AnnualFocusStreakSnapshot(
      streak: streak < 0 ? 0 : streak,
      lastIncrementAt: lastIncrementAtMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastIncrementAtMs, isUtc: true),
    );
  }

  static Future<void> _persistSnapshot(
    SharedPreferences prefs,
    AnnualFocusStreakSnapshot snapshot,
  ) async {
    await prefs.setInt(_streakKey, snapshot.streak);
    if (snapshot.lastIncrementAt != null) {
      await prefs.setInt(
        _lastIncrementAtKey,
        snapshot.lastIncrementAt!.toUtc().millisecondsSinceEpoch,
      );
    }
  }

  @visibleForTesting
  static void resetForTesting() {
    _inFlightSync = null;
  }
}
