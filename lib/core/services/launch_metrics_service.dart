import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'billing_service.dart';
import 'onboarding_service.dart';

class LaunchMetricsService {
  LaunchMetricsService._();

  static const _firstLaunchAtKey = 'metrics_first_launch_at';
  static const _activationAtKey = 'metrics_activation_at';
  static const _firstUnlockAtKey = 'metrics_first_unlock_at';
  static const _appOpenDatesKey = 'metrics_open_dates';
  static const _paidActivatedAtKey = 'metrics_paid_activated_at';
  static const _refundReasonMapKey = 'metrics_refund_reason_map';
  static const _complaintThemeMapKey = 'metrics_complaint_theme_map';
  static const _ratingSamplesKey = 'metrics_rating_samples';
  static const _crashCountKey = 'metrics_crash_count';
  static const _anrCountKey = 'metrics_anr_count';

  static Future<void> markAppOpened() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();

    if (!prefs.containsKey(_firstLaunchAtKey)) {
      await prefs.setString(_firstLaunchAtKey, now.toIso8601String());
    }

    final dates = prefs.getStringList(_appOpenDatesKey) ?? <String>[];
    final today = _dateOnly(now);
    if (!dates.contains(today)) {
      dates.add(today);
      await prefs.setStringList(_appOpenDatesKey, dates);
    }
  }

  static Future<void> markActivationIfEligible({
    required bool allPermissionsEnabled,
    required OnboardingProgress onboardingProgress,
  }) async {
    if (!allPermissionsEnabled || !onboardingProgress.isComplete) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey(_activationAtKey)) {
      await prefs.setString(_activationAtKey, DateTime.now().toIso8601String());
    }
  }

  static Future<void> markFirstUnlockSuccess() async {
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey(_firstUnlockAtKey)) {
      await prefs.setString(_firstUnlockAtKey, DateTime.now().toIso8601String());
    }
  }

  static Future<void> markBillingStatus(BillingStatus status) async {
    if (status != BillingStatus.active) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey(_paidActivatedAtKey)) {
      await prefs.setString(_paidActivatedAtKey, DateTime.now().toIso8601String());
    }
  }

  static Future<void> logRefundReason(String reason) async {
    final prefs = await SharedPreferences.getInstance();
    final map = _readCountMap(prefs.getString(_refundReasonMapKey));
    map[reason] = (map[reason] ?? 0) + 1;
    await prefs.setString(_refundReasonMapKey, jsonEncode(map));
  }

  static Future<void> logComplaintTheme(String theme) async {
    final prefs = await SharedPreferences.getInstance();
    final map = _readCountMap(prefs.getString(_complaintThemeMapKey));
    map[theme] = (map[theme] ?? 0) + 1;
    await prefs.setString(_complaintThemeMapKey, jsonEncode(map));
  }

  static Future<void> logRatingSample(double rating) async {
    final prefs = await SharedPreferences.getInstance();
    final samples = prefs.getStringList(_ratingSamplesKey) ?? <String>[];
    samples.add(rating.toStringAsFixed(2));
    final trimmed = samples.length > 60 ? samples.sublist(samples.length - 60) : samples;
    await prefs.setStringList(_ratingSamplesKey, trimmed);
  }

  static Future<void> incrementCrashCount() async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getInt(_crashCountKey) ?? 0;
    await prefs.setInt(_crashCountKey, current + 1);
  }

  static Future<void> incrementAnrCount() async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getInt(_anrCountKey) ?? 0;
    await prefs.setInt(_anrCountKey, current + 1);
  }

  static Future<LaunchSuccessMetricsModel> getSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    final firstLaunch = _parseDateTime(prefs.getString(_firstLaunchAtKey));
    final activation = _parseDateTime(prefs.getString(_activationAtKey));
    final firstUnlock = _parseDateTime(prefs.getString(_firstUnlockAtKey));
    final paidActivated = _parseDateTime(prefs.getString(_paidActivatedAtKey));
    final openDates = prefs.getStringList(_appOpenDatesKey) ?? <String>[];
    final crashCount = prefs.getInt(_crashCountKey) ?? 0;
    final anrCount = prefs.getInt(_anrCountKey) ?? 0;

    final day1ActivationRate = _computeDay1ActivationRate(firstLaunch, activation);
    final firstSessionSuccessRate = _computeFirstSessionSuccessRate(firstLaunch, firstUnlock);
    final crashFreeUsersRate = crashCount == 0 ? 100.0 : 0.0;
    final anrRate = anrCount == 0 ? 0.0 : 100.0;
    final retention7dPaidRate = _computeRetention7dPaidRate(paidActivated, openDates);

    final refundMap = _readCountMap(prefs.getString(_refundReasonMapKey));
    final complaintMap = _readCountMap(prefs.getString(_complaintThemeMapKey));
    final ratingSamples = (prefs.getStringList(_ratingSamplesKey) ?? <String>[])
        .map(double.tryParse)
        .whereType<double>()
        .toList();

    final refundRate = refundMap.values.fold<int>(0, (a, b) => a + b) > 0 ? 100.0 : 0.0;

    return LaunchSuccessMetricsModel(
      day1ActivationRate: day1ActivationRate,
      firstSessionSuccessRate: firstSessionSuccessRate,
      crashFreeUsersRate: crashFreeUsersRate,
      anrRate: anrRate,
      retention7DayPaidRate: retention7dPaidRate,
      refundRate: refundRate,
      topRefundReasons: _topReasons(refundMap, max: 3),
      averageRatingTrend: _ratingTrend(ratingSamples),
      topComplaintThemes: _topReasons(complaintMap, max: 3),
    );
  }

  static DateTime? _parseDateTime(String? value) {
    if (value == null) return null;
    return DateTime.tryParse(value);
  }

  static String _dateOnly(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static double _computeDay1ActivationRate(DateTime? firstLaunch, DateTime? activation) {
    if (firstLaunch == null || activation == null) return 0.0;
    return activation.difference(firstLaunch).inHours <= 24 ? 100.0 : 0.0;
  }

  static double _computeFirstSessionSuccessRate(DateTime? firstLaunch, DateTime? firstUnlock) {
    if (firstLaunch == null || firstUnlock == null) return 0.0;
    return firstUnlock.difference(firstLaunch).inMinutes <= 30 ? 100.0 : 0.0;
  }

  static double _computeRetention7dPaidRate(DateTime? paidActivated, List<String> openDates) {
    if (paidActivated == null || openDates.isEmpty) return 0.0;
    final day7 = paidActivated.add(const Duration(days: 7));
    final retained = openDates.any((d) {
      final parsed = DateTime.tryParse(d);
      if (parsed == null) return false;
      return !parsed.isBefore(day7);
    });
    return retained ? 100.0 : 0.0;
  }

  static Map<String, int> _readCountMap(String? jsonRaw) {
    if (jsonRaw == null || jsonRaw.isEmpty) return <String, int>{};
    final decoded = jsonDecode(jsonRaw);
    if (decoded is! Map) return <String, int>{};
    final out = <String, int>{};
    for (final entry in decoded.entries) {
      final key = entry.key.toString();
      final value = (entry.value as num?)?.toInt() ?? 0;
      out[key] = value;
    }
    return out;
  }

  static List<String> _topReasons(Map<String, int> map, {required int max}) {
    final sorted = map.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.take(max).map((e) => '${e.key} (${e.value})').toList();
  }

  static List<String> _ratingTrend(List<double> samples) {
    if (samples.isEmpty) {
      return const <String>['No ratings logged yet'];
    }
    final recent = samples.length <= 7 ? samples : samples.sublist(samples.length - 7);
    final avg = recent.reduce((a, b) => a + b) / recent.length;
    final direction = recent.length >= 2 && recent.last >= recent.first ? 'Up/Stable' : 'Down';
    return <String>[
      'Last ${recent.length} samples avg: ${avg.toStringAsFixed(2)}',
      'Trend: $direction',
    ];
  }
}
