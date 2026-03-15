import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'billing_service.dart';
import 'onboarding_service.dart';

class LaunchMetricsService {
  LaunchMetricsService._();

  static const double crashFreeUsersTarget = 99.5;
  static const double anrTargetMax = 0.3;
  static const int startupBudgetMs = 1800;

  static const _firstLaunchAtKey = 'metrics_first_launch_at';
  static const _activationAtKey = 'metrics_activation_at';
  static const _firstUnlockAtKey = 'metrics_first_unlock_at';
  static const _appOpenDatesKey = 'metrics_open_dates';
  static const _paidActivatedAtKey = 'metrics_paid_activated_at';
  static const _refundReasonMapKey = 'metrics_refund_reason_map';
  static const _complaintThemeMapKey = 'metrics_complaint_theme_map';
  static const _ratingSamplesKey = 'metrics_rating_samples';
  static const _appOpenCountKey = 'metrics_app_open_count';
  static const _startupSamplesMsKey = 'metrics_startup_samples_ms';
  static const _sessionHeapSamplesMbKey = 'metrics_session_heap_samples_mb';
  static const _sessionPssSamplesMbKey = 'metrics_session_pss_samples_mb';
  static const _sessionBatterySamplesKey = 'metrics_session_battery_samples';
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

    final appOpenCount = prefs.getInt(_appOpenCountKey) ?? 0;
    await prefs.setInt(_appOpenCountKey, appOpenCount + 1);
  }

  static Future<void> markStartupCompleted({required int startupMs}) async {
    final prefs = await SharedPreferences.getInstance();
    final samples = prefs.getStringList(_startupSamplesMsKey) ?? <String>[];
    samples.add(startupMs.toString());
    final trimmed = samples.length > 120 ? samples.sublist(samples.length - 120) : samples;
    await prefs.setStringList(_startupSamplesMsKey, trimmed);
  }

  static Future<void> recordLongSessionVitals({
    required double usedHeapMb,
    required double processPssMb,
    required int batteryPercent,
    DateTime? sampledAt,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final at = sampledAt ?? DateTime.now();

    final heap = prefs.getStringList(_sessionHeapSamplesMbKey) ?? <String>[];
    heap.add(usedHeapMb.toStringAsFixed(2));
    await prefs.setStringList(
      _sessionHeapSamplesMbKey,
      heap.length > 200 ? heap.sublist(heap.length - 200) : heap,
    );

    final pss = prefs.getStringList(_sessionPssSamplesMbKey) ?? <String>[];
    pss.add(processPssMb.toStringAsFixed(2));
    await prefs.setStringList(
      _sessionPssSamplesMbKey,
      pss.length > 200 ? pss.sublist(pss.length - 200) : pss,
    );

    if (batteryPercent >= 0 && batteryPercent <= 100) {
      final battery = prefs.getStringList(_sessionBatterySamplesKey) ?? <String>[];
      battery.add('${at.millisecondsSinceEpoch}:$batteryPercent');
      await prefs.setStringList(
        _sessionBatterySamplesKey,
        battery.length > 200 ? battery.sublist(battery.length - 200) : battery,
      );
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
    final appOpenCount = prefs.getInt(_appOpenCountKey) ?? 0;
    final crashCount = prefs.getInt(_crashCountKey) ?? 0;
    final anrCount = prefs.getInt(_anrCountKey) ?? 0;
    final startupSamples = (prefs.getStringList(_startupSamplesMsKey) ?? <String>[])
      .map(int.tryParse)
      .whereType<int>()
      .toList(growable: false);
    final heapSamples = (prefs.getStringList(_sessionHeapSamplesMbKey) ?? <String>[])
      .map(double.tryParse)
      .whereType<double>()
      .toList(growable: false);
    final pssSamples = (prefs.getStringList(_sessionPssSamplesMbKey) ?? <String>[])
      .map(double.tryParse)
      .whereType<double>()
      .toList(growable: false);
    final batterySamples = prefs.getStringList(_sessionBatterySamplesKey) ?? <String>[];

    final day1ActivationRate = _computeDay1ActivationRate(firstLaunch, activation);
    final firstSessionSuccessRate = _computeFirstSessionSuccessRate(firstLaunch, firstUnlock);
    final crashFreeUsersRate = _computeCrashFreeUsersRate(crashCount, appOpenCount);
    final anrRate = _computeAnrRate(anrCount, appOpenCount);
    final averageStartupTimeMs = _averageInt(startupSamples);
    final p95StartupTimeMs = _percentileInt(startupSamples, 95);
    final longSessionMemoryP95Mb =
      _percentileDouble(pssSamples.isNotEmpty ? pssSamples : heapSamples, 95);
    final longSessionBatteryDrainPerHour = _batteryDrainPerHour(batterySamples);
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
      crashFreeUsersTarget: crashFreeUsersTarget,
      anrTargetMax: anrTargetMax,
      startupBudgetMs: startupBudgetMs,
      averageStartupTimeMs: averageStartupTimeMs,
      p95StartupTimeMs: p95StartupTimeMs,
      longSessionMemoryP95Mb: longSessionMemoryP95Mb,
      longSessionBatteryDrainPerHour: longSessionBatteryDrainPerHour,
      sampledSessionCount: pssSamples.isNotEmpty ? pssSamples.length : heapSamples.length,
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

  static double _computeCrashFreeUsersRate(int crashCount, int denominator) {
    if (denominator <= 0) {
      return 100.0;
    }
    final ratio = 1.0 - (crashCount / denominator);
    return (ratio * 100).clamp(0.0, 100.0);
  }

  static double _computeAnrRate(int anrCount, int denominator) {
    if (denominator <= 0) {
      return 0.0;
    }
    return ((anrCount / denominator) * 100).clamp(0.0, 100.0);
  }

  static double _averageInt(List<int> values) {
    if (values.isEmpty) {
      return 0.0;
    }
    final total = values.fold<int>(0, (a, b) => a + b);
    return total / values.length;
  }

  static double _percentileInt(List<int> values, int percentile) {
    if (values.isEmpty) {
      return 0.0;
    }
    final sorted = List<int>.from(values)..sort();
    final index = (((percentile / 100) * sorted.length).ceil() - 1)
        .clamp(0, sorted.length - 1);
    return sorted[index].toDouble();
  }

  static double _percentileDouble(List<double> values, int percentile) {
    if (values.isEmpty) {
      return 0.0;
    }
    final sorted = List<double>.from(values)..sort();
    final index = (((percentile / 100) * sorted.length).ceil() - 1)
        .clamp(0, sorted.length - 1);
    return sorted[index];
  }

  static double _batteryDrainPerHour(List<String> samples) {
    if (samples.length < 2) {
      return 0.0;
    }
    final parsed = <(int ts, int battery)>[];
    for (final item in samples) {
      final parts = item.split(':');
      if (parts.length != 2) {
        continue;
      }
      final ts = int.tryParse(parts[0]);
      final level = int.tryParse(parts[1]);
      if (ts == null || level == null) {
        continue;
      }
      parsed.add((ts, level));
    }
    if (parsed.length < 2) {
      return 0.0;
    }

    parsed.sort((a, b) => a.$1.compareTo(b.$1));
    final first = parsed.first;
    final last = parsed.last;
    final elapsedMs = (last.$1 - first.$1).toDouble();
    if (elapsedMs <= 0) {
      return 0.0;
    }

    final batteryDrop = (first.$2 - last.$2).toDouble();
    if (batteryDrop <= 0) {
      return 0.0;
    }
    final hours = elapsedMs / const Duration(hours: 1).inMilliseconds;
    if (hours <= 0) {
      return 0.0;
    }
    return batteryDrop / hours;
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
