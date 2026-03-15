import 'package:flutter/material.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/services/launch_metrics_service.dart';
import '../../../../core/services/native_channel_service.dart';

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({super.key});

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  final _db = DatabaseHelper.instance;
  StudyStatModel? _today;
  List<StudyStatModel> _weekly = const [];
  List<StudyStatModel> _monthly = const [];
  List<DifficultyAnalyticsModel> _difficultyAnalytics = const [];
  MonitoringDiagnosticsModel? _diagnostics;
  LaunchSuccessMetricsModel? _launchMetrics;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final stat = await _db.getTodayStats();
    final weekly = await _db.getStudyStatsRange(days: 7);
    final monthly = await _db.getStudyStatsRange(days: 30);
    final difficultyAnalytics = await _db.getDifficultyAnalytics();
    final diagnostics = await NativeChannelService.getMonitoringDiagnostics();
    final launchMetrics = await LaunchMetricsService.getSnapshot();
    if (!mounted) {
      return;
    }
    setState(() {
      _today = stat;
      _weekly = weekly;
      _monthly = monthly;
      _difficultyAnalytics = difficultyAnalytics;
      _diagnostics = diagnostics;
      _launchMetrics = launchMetrics;
    });
  }

  @override
  Widget build(BuildContext context) {
    final minutesSaved = _today == null
        ? 0.0
        : _today!.distractionSecondsPrevented / 60;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Study Statistics', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 16),
          if (_today == null)
            const Center(child: Text('No stats yet. Answer quiz questions first.'))
          else ...[
            _StatCard(
              icon: Icons.quiz_outlined,
              label: 'Study Questions Answered',
              value: _today!.questionsAnswered.toString(),
            ),
            _StatCard(
              icon: Icons.local_fire_department_outlined,
              label: 'Study Streak',
              value: '${_today!.streak} day(s)',
            ),
            _StatCard(
              icon: Icons.timer_outlined,
              label: 'Time Saved From Distractions',
              value: '${minutesSaved.toStringAsFixed(1)} min',
            ),
          ],
          const SizedBox(height: 12),
          _MetricChartSection(
            title: 'Study Questions Answered',
            weeklyValues: _weekly.map((e) => e.questionsAnswered.toDouble()).toList(),
            monthlyValues: _monthly.map((e) => e.questionsAnswered.toDouble()).toList(),
            weeklyLabel: 'Weekly',
            monthlyLabel: 'Monthly',
          ),
          _MetricChartSection(
            title: 'Study Streak',
            weeklyValues: _weekly.map((e) => e.streak.toDouble()).toList(),
            monthlyValues: _monthly.map((e) => e.streak.toDouble()).toList(),
            weeklyLabel: 'Weekly',
            monthlyLabel: 'Monthly',
          ),
          _MetricChartSection(
            title: 'Time Saved From Distractions (min)',
            weeklyValues: _weekly
                .map((e) => (e.distractionSecondsPrevented / 60.0))
                .toList(),
            monthlyValues: _monthly
                .map((e) => (e.distractionSecondsPrevented / 60.0))
                .toList(),
            weeklyLabel: 'Weekly',
            monthlyLabel: 'Monthly',
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Difficulty Success Rates',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (_difficultyAnalytics.isEmpty)
                    const Text('No difficulty analytics yet.')
                  else
                    ..._difficultyAnalytics.map(
                      (item) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.difficulty.toUpperCase()),
                        subtitle: Text(
                          'Correct ${item.correctAttempts}/${item.totalAttempts}',
                        ),
                        trailing: Text(
                          '${(item.successRate * 100).toStringAsFixed(1)}%',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_diagnostics != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Runtime Performance Diagnostics',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text('Monitor profile: ${_diagnostics!.monitorProfile}'),
                    Text('Average poll delay: ${_diagnostics!.averagePollDelayMs.toStringAsFixed(0)} ms'),
                    Text('Lock triggers: ${_diagnostics!.lockTriggers}'),
                    Text('Loop count: ${_diagnostics!.loopCount}'),
                    Text('Heap usage: ${_diagnostics!.usedHeapMb.toStringAsFixed(1)} MB'),
                    Text('Process PSS: ${_diagnostics!.processPssMb.toStringAsFixed(1)} MB'),
                    Text(
                      _diagnostics!.batteryPercent < 0
                          ? 'Battery level: unavailable'
                          : 'Battery level: ${_diagnostics!.batteryPercent}%',
                    ),
                    if (_diagnostics!.lastTriggerAt != null)
                      Text('Last lock trigger: ${_diagnostics!.lastTriggerAt!.toLocal()}'),
                    const SizedBox(height: 8),
                    const Text(
                      'Use this on low and mid-range devices during internal testing to confirm balanced battery and memory behavior.',
                    ),
                  ],
                ),
              ),
            ),
          if (_launchMetrics != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Paid App Success Metrics (First 30 Days)', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    _KpiRow(label: 'Day-1 activation rate', value: '${_launchMetrics!.day1ActivationRate.toStringAsFixed(1)}%'),
                    _KpiRow(label: 'First-session unlock success', value: '${_launchMetrics!.firstSessionSuccessRate.toStringAsFixed(1)}%'),
                    _KpiRow(label: 'Crash-free users', value: '${_launchMetrics!.crashFreeUsersRate.toStringAsFixed(1)}%'),
                    _KpiRow(label: 'ANR rate', value: '${_launchMetrics!.anrRate.toStringAsFixed(1)}%'),
                    _KpiRow(label: '7-day retention (paid)', value: '${_launchMetrics!.retention7DayPaidRate.toStringAsFixed(1)}%'),
                    _KpiRow(label: 'Refund rate', value: '${_launchMetrics!.refundRate.toStringAsFixed(1)}%'),
                    const SizedBox(height: 8),
                    Text('Top refund reasons: ${_launchMetrics!.topRefundReasons.isEmpty ? 'None yet' : _launchMetrics!.topRefundReasons.join(', ')}'),
                    const SizedBox(height: 4),
                    Text('Average rating trend: ${_launchMetrics!.averageRatingTrend.join(' | ')}'),
                    const SizedBox(height: 4),
                    Text('Top complaint themes: ${_launchMetrics!.topComplaintThemes.isEmpty ? 'None yet' : _launchMetrics!.topComplaintThemes.join(', ')}'),
                    const SizedBox(height: 8),
                    const Text('Use support logging and Play Console review triage daily during first 2 weeks post-launch.'),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _KpiRow extends StatelessWidget {
  const _KpiRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(value, style: Theme.of(context).textTheme.titleSmall),
        ],
      ),
    );
  }
}

class _MetricChartSection extends StatelessWidget {
  const _MetricChartSection({
    required this.title,
    required this.weeklyValues,
    required this.monthlyValues,
    required this.weeklyLabel,
    required this.monthlyLabel,
  });

  final String title;
  final List<double> weeklyValues;
  final List<double> monthlyValues;
  final String weeklyLabel;
  final String monthlyLabel;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            Text(weeklyLabel, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            _MiniBarChart(values: weeklyValues, barColor: Colors.teal),
            const SizedBox(height: 10),
            Text(monthlyLabel, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            _MiniBarChart(values: monthlyValues, barColor: Colors.orange),
          ],
        ),
      ),
    );
  }
}

class _MiniBarChart extends StatelessWidget {
  const _MiniBarChart({
    required this.values,
    required this.barColor,
  });

  final List<double> values;
  final Color barColor;

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) {
      return const SizedBox(
        height: 68,
        child: Center(child: Text('No data')),
      );
    }

    final maxValue = values.reduce((a, b) => a > b ? a : b);
    final safeMax = maxValue <= 0 ? 1.0 : maxValue;

    return SizedBox(
      height: 78,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: values.map((v) {
          final normalized = (v / safeMax).clamp(0.0, 1.0);
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1.5),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: FractionallySizedBox(
                  heightFactor: normalized,
                  child: Container(
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(label),
        trailing: Text(value, style: Theme.of(context).textTheme.titleMedium),
      ),
    );
  }
}
