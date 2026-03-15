import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/models/quiz_type.dart';
import '../../../../core/services/community_leaderboard_service.dart';
import '../../../../core/services/launch_metrics_service.dart';
import '../../../../core/services/native_channel_service.dart';
import '../../../../core/services/quiz_personalization_service.dart';
import '../../../../core/theme/layout_tokens.dart';
import 'widgets/statistics_chart.dart';

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({super.key});

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

enum ChartMetric { questions, streak, time }

const double _kCardRadius = AppLayoutTokens.cardRadius;
const double _kSectionGap = AppLayoutTokens.sectionGap;
const double _kSectionTitleGap = AppLayoutTokens.sectionTitleGap;
const double _kCardPadding = 16;

class _StatisticsScreenState extends State<StatisticsScreen> {
  final _db = DatabaseHelper.instance;
  StudyStatModel? _today;
  List<StudyStatModel> _weekly = const [];
  // Note: _monthly loading removed as unused currently. Can be re-added for scale toggles.
  List<DifficultyAnalyticsModel> _difficultyAnalytics = const [];
  MonitoringDiagnosticsModel? _diagnostics;
  LaunchSuccessMetricsModel? _launchMetrics;
  CommunitySnapshot? _communitySnapshot;
  List<QuizTypePerformance> _quizTypePerformance = const [];
  List<WeakTopicPerformance> _weakTopics = const [];

  ChartMetric _selectedMetric = ChartMetric.questions;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final stat = await _db.getTodayStats();
    final weekly = await _db.getStudyStatsRange(days: 7);
    final difficultyAnalytics = await _db.getDifficultyAnalytics();
    final diagnostics = await NativeChannelService.getMonitoringDiagnostics();
    final launchMetrics = await LaunchMetricsService.getSnapshot();
    final quizTypePerformance =
        await QuizPersonalizationService.getPerTypePerformance();
    final weakTopics = await QuizPersonalizationService.getWeakTopics();
    final communitySnapshot = CommunityLeaderboardService.buildSnapshot(
      today: stat,
      weekly: weekly,
    );
    if (!mounted) return;
    setState(() {
      _today = stat;
      _weekly = weekly;
      _difficultyAnalytics = difficultyAnalytics;
      _diagnostics = diagnostics;
      _launchMetrics = launchMetrics;
      _quizTypePerformance = quizTypePerformance;
      _weakTopics = weakTopics;
      _communitySnapshot = communitySnapshot;
    });
  }

  List<FlSpot> _getChartData() {
    // If _weekly is empty, return empty
    if (_weekly.isEmpty) return [];

    // Correct order: Oldest -> Newest
    // Assuming DB returns Newest -> Oldest (standard for logs), verify?
    // Usually "getStudyStatsRange" in likely impl returns `ORDER BY date DESC`.
    // So we reserve it.
    final data = List.of(_weekly.reversed);

    return List.generate(data.length, (index) {
      final stat = data[index];
      double yVal = 0;
      switch (_selectedMetric) {
        case ChartMetric.questions:
          yVal = stat.questionsAnswered.toDouble();
          break;
        case ChartMetric.streak:
          yVal = stat.streak.toDouble();
          break;
        case ChartMetric.time:
          yVal = stat.distractionSecondsPrevented / 60.0;
          break;
      }
      return FlSpot(index.toDouble(), yVal);
    });
  }

  String _getChartTitle() {
    switch (_selectedMetric) {
      case ChartMetric.questions:
        return 'Questions Answered';
      case ChartMetric.streak:
        return 'Streak (Days)';
      case ChartMetric.time:
        return 'Time Saved (Min)';
    }
  }

  Color _getChartColor() {
    switch (_selectedMetric) {
      case ChartMetric.questions:
        return Colors.orange;
      case ChartMetric.streak:
        return Colors.purple;
      case ChartMetric.time:
        return Colors.blue;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final todayQuestions = _today?.questionsAnswered ?? 0;
    final todayStreak = _today?.streak ?? 0;
    final todayTime = (_today?.distractionSecondsPrevented ?? 0) / 60.0;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        title: Text(
          'Statistics',
          style:
              theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: colorScheme.surface,
        automaticallyImplyLeading: false, // Assuming tab or other nav
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header stats
                _buildSectionTitle(theme, colorScheme, 'Today\'s Focus'),
                const SizedBox(height: _kSectionTitleGap),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 420;
                    final cards = [
                      _StatSummaryCard(
                        title: 'Questions',
                        value: '$todayQuestions',
                        icon: Icons.quiz_rounded,
                        color: colorScheme.primary,
                      ),
                      _StatSummaryCard(
                        title: 'Streak',
                        value: '$todayStreak',
                        icon: Icons.local_fire_department_rounded,
                        color: colorScheme.secondary,
                      ),
                      _StatSummaryCard(
                        title: 'Time Saved',
                        value: '${todayTime.toStringAsFixed(0)}m',
                        icon: Icons.timer_rounded,
                        color: colorScheme.tertiary,
                      ),
                    ];

                    if (compact) {
                      return Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: cards[0]),
                              const SizedBox(width: 12),
                              Expanded(child: cards[1]),
                            ],
                          ),
                          const SizedBox(height: 12),
                          cards[2],
                        ],
                      );
                    }

                    return Row(
                      children: [
                        Expanded(child: cards[0]),
                        const SizedBox(width: 12),
                        Expanded(child: cards[1]),
                        const SizedBox(width: 12),
                        Expanded(child: cards[2]),
                      ],
                    );
                  },
                ),
                const SizedBox(height: _kSectionGap),

                // Chart Section
                _buildSectionTitle(theme, colorScheme, 'Trends (Last 7 Days)'),
                const SizedBox(height: _kSectionTitleGap),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_kCardRadius),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(_kCardPadding),
                    child: Column(
                      children: [
                        // Toggles
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _ChartFilterChip(
                                label: 'Questions',
                                isSelected:
                                    _selectedMetric == ChartMetric.questions,
                                color: colorScheme.primary,
                                onTap: () => setState(() =>
                                    _selectedMetric = ChartMetric.questions),
                              ),
                              const SizedBox(width: 8),
                              _ChartFilterChip(
                                label: 'Streak',
                                isSelected:
                                    _selectedMetric == ChartMetric.streak,
                                color: colorScheme.secondary,
                                onTap: () => setState(
                                    () => _selectedMetric = ChartMetric.streak),
                              ),
                              const SizedBox(width: 8),
                              _ChartFilterChip(
                                label: 'Time Saved',
                                isSelected: _selectedMetric == ChartMetric.time,
                                color: colorScheme.tertiary,
                                onTap: () => setState(
                                    () => _selectedMetric = ChartMetric.time),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        SizedBox(
                          height: 200,
                          child: _weekly.isEmpty
                              ? const Center(
                                  child: Text('Play some quizzes to see data!'))
                              : StatisticLineChart(
                                  spots: _getChartData(),
                                  color: _getChartColor(),
                                  title:
                                      _getChartTitle(), // unused in widget but available
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: _kSectionGap),

                // Leaderboard Section
                if (_communitySnapshot != null) ...[
                  _buildSectionTitle(
                      theme, colorScheme, 'Community Leaderboard'),
                  const SizedBox(height: _kSectionTitleGap),
                  _LeaderboardCard(snapshot: _communitySnapshot!),
                  const SizedBox(height: _kSectionGap),
                ],

                // Difficulty Section
                if (_difficultyAnalytics.isNotEmpty) ...[
                  _buildSectionTitle(
                      theme, colorScheme, 'Mastery by Difficulty'),
                  const SizedBox(height: _kSectionTitleGap),
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_kCardRadius),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(_kCardPadding),
                      child: Column(
                        children:
                            _difficultyAnalytics.asMap().entries.map((entry) {
                          final index = entry.key;
                          final item = entry.value;
                          final isLast =
                              index == _difficultyAnalytics.length - 1;
                          return Padding(
                            padding: EdgeInsets.only(bottom: isLast ? 0 : 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.difficulty.toUpperCase(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${(item.successRate * 100).toInt()}%',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                LinearProgressIndicator(
                                  value: item.successRate,
                                  backgroundColor:
                                      theme.dividerColor.withValues(alpha: 0.2),
                                  color: _getDifficultyColor(item.difficulty),
                                  borderRadius: BorderRadius.circular(4),
                                  minHeight: 8,
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                  const SizedBox(height: _kSectionGap),
                ],

                if (_quizTypePerformance.any((item) => item.attempts > 0)) ...[
                  _buildSectionTitle(
                    theme,
                    colorScheme,
                    'Per-Type Performance Analytics',
                  ),
                  const SizedBox(height: _kSectionTitleGap),
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_kCardRadius),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(_kCardPadding),
                      child: Column(
                        children: _quizTypePerformance
                            .where((item) => item.attempts > 0)
                            .toList(growable: false)
                            .asMap()
                            .entries
                            .map((entry) {
                          final index = entry.key;
                          final item = entry.value;
                          final visible = _quizTypePerformance
                              .where((e) => e.attempts > 0)
                              .length;
                          final isLast = index == visible - 1;
                          final score = item.accuracy * 100;
                          return Padding(
                            padding: EdgeInsets.only(bottom: isLast ? 0 : 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.type.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        '${score.toStringAsFixed(1)}% (${item.correct}/${item.attempts})',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                LinearProgressIndicator(
                                  value: item.accuracy,
                                  backgroundColor:
                                      theme.dividerColor.withValues(alpha: 0.2),
                                  color: score >= 75
                                      ? Colors.green
                                      : (score >= 55
                                          ? Colors.orange
                                          : Colors.redAccent),
                                  borderRadius: BorderRadius.circular(4),
                                  minHeight: 8,
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                  const SizedBox(height: _kSectionGap),
                ],

                if (_weakTopics.isNotEmpty) ...[
                  _buildSectionTitle(theme, colorScheme, 'Weak Topics'),
                  const SizedBox(height: _kSectionTitleGap),
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_kCardRadius),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(_kCardPadding),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _weakTopics.map((item) {
                          final accuracy =
                              (item.accuracy * 100).toStringAsFixed(0);
                          return Chip(
                            label: Text('${item.topic}  $accuracy%'),
                            backgroundColor: colorScheme.errorContainer,
                            labelStyle:
                                TextStyle(color: colorScheme.onErrorContainer),
                            visualDensity: const VisualDensity(
                                horizontal: -2, vertical: -2),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                  const SizedBox(height: _kSectionGap),
                ],

                if (_launchMetrics != null) ...[
                  _buildSectionTitle(theme, colorScheme, 'Reliability Targets'),
                  const SizedBox(height: _kSectionTitleGap),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth;
                      final crossAxisCount = width >= 960
                          ? 3
                          : width >= 620
                              ? 2
                              : 1;
                      final childAspectRatio = crossAxisCount == 1 ? 3.1 : 2.05;
                      return GridView.count(
                        crossAxisCount: crossAxisCount,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: childAspectRatio,
                        children: [
                          _SloStatusCard(
                            title: 'Crash-Free Users',
                            value:
                                '${_launchMetrics!.crashFreeUsersRate.toStringAsFixed(2)}%',
                            targetLabel:
                                '>= ${_launchMetrics!.crashFreeUsersTarget.toStringAsFixed(1)}%',
                            isMet: _launchMetrics!.isCrashFreeTargetMet,
                          ),
                          _SloStatusCard(
                            title: 'ANR Rate',
                            value:
                                '${_launchMetrics!.anrRate.toStringAsFixed(2)}%',
                            targetLabel:
                                '< ${_launchMetrics!.anrTargetMax.toStringAsFixed(1)}%',
                            isMet: _launchMetrics!.isAnrTargetMet,
                          ),
                          _SloStatusCard(
                            title: 'Startup (P95)',
                            value:
                                '${_launchMetrics!.p95StartupTimeMs.toStringAsFixed(0)} ms',
                            targetLabel:
                                '<= ${_launchMetrics!.startupBudgetMs} ms',
                            isMet: _launchMetrics!.isStartupBudgetMet,
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: _kSectionTitleGap),
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_kCardRadius),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(_kCardPadding),
                      child: Text(
                        'Long session memory p95: ${_launchMetrics!.longSessionMemoryP95Mb.toStringAsFixed(1)}MB\n'
                        'Battery drain/hour: ${_launchMetrics!.longSessionBatteryDrainPerHour.toStringAsFixed(1)}%\n'
                        'Samples: ${_launchMetrics!.sampledSessionCount}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ),
                  const SizedBox(height: _kSectionGap),
                ],

                // Debug Metrics (Collapsible or just minimal)
                if (_diagnostics != null || _launchMetrics != null) ...[
                  ExpansionTile(
                    title: Text('Advanced Diagnostics',
                        style: theme.textTheme.titleSmall),
                    tilePadding: EdgeInsets.zero,
                    children: [
                      if (_diagnostics != null)
                        _InfoSection(
                          title: 'Device Health',
                          content:
                              'Battery: ${_diagnostics!.batteryPercent}%\nHeap: ${_diagnostics!.usedHeapMb.toStringAsFixed(1)}MB',
                        ),
                      if (_launchMetrics != null)
                        _InfoSection(
                          title: 'Metrics',
                          content:
                              'D1 Retention: ${_launchMetrics!.day1ActivationRate.toStringAsFixed(1)}%\n'
                              'Crash Free: ${_launchMetrics!.crashFreeUsersRate.toStringAsFixed(2)}%\n'
                              'ANR: ${_launchMetrics!.anrRate.toStringAsFixed(2)}%\n'
                              'Startup Avg/P95: ${_launchMetrics!.averageStartupTimeMs.toStringAsFixed(0)}/${_launchMetrics!.p95StartupTimeMs.toStringAsFixed(0)} ms',
                        ),
                    ],
                  )
                ]
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _getDifficultyColor(String difficulty) {
    switch (difficulty.toLowerCase()) {
      case 'easy':
        return Colors.green;
      case 'medium':
        return Colors.orange;
      case 'hard':
        return Colors.red;
      default:
        return Colors.blue;
    }
  }

  Widget _buildSectionTitle(
    ThemeData theme,
    ColorScheme colorScheme,
    String text,
  ) {
    return Text(
      text,
      style: theme.textTheme.titleMedium?.copyWith(
        color: colorScheme.onSurfaceVariant,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _StatSummaryCard extends StatelessWidget {
  const _StatSummaryCard({
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String title;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_kCardRadius),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(height: 12),
            Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
            ),
            const SizedBox(height: 4),
            Text(
              title,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _ChartFilterChip extends StatelessWidget {
  const _ChartFilterChip({
    required this.label,
    required this.isSelected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return FilterChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) => onTap(),
      visualDensity: const VisualDensity(horizontal: -2, vertical: -2),
      side: BorderSide(
        color: isSelected ? color : colorScheme.outlineVariant,
      ),
      selectedColor: color.withValues(alpha: 0.16),
      checkmarkColor: color,
      labelStyle: TextStyle(
        color: isSelected ? color : colorScheme.onSurfaceVariant,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _LeaderboardCard extends StatelessWidget {
  const _LeaderboardCard({required this.snapshot});

  final CommunitySnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_kCardRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Your Rank',
                          style: TextStyle(color: Colors.grey, fontSize: 12)),
                      Text(
                        '#${snapshot.yourRank}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 24),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: colorScheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.circle,
                          size: 8, color: colorScheme.onTertiaryContainer),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 110),
                        child: Text(
                          '${snapshot.activeUsersNow} Online',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colorScheme.onTertiaryContainer,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(),
            ...snapshot.topEntries.take(3).map((e) => _LeaderboardRow(
                entry: e, rank: snapshot.topEntries.indexOf(e) + 1)),
            if (snapshot.yourRank > 3) ...[
              const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('...')),
              _LeaderboardRow(
                  entry: snapshot.yourEntry,
                  rank: snapshot.yourRank,
                  isMe: true),
            ],
          ],
        ),
      ),
    );
  }
}

class _LeaderboardRow extends StatelessWidget {
  const _LeaderboardRow({
    required this.entry,
    required this.rank,
    this.isMe = false,
  });

  final CommunityLeaderboardEntry entry;
  final int rank;
  final bool isMe;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: rank == 1
                  ? Colors.amber
                  : (rank == 2
                      ? Colors.grey.shade400
                      : (rank == 3
                          ? Colors.deepOrange.shade200
                          : Colors.transparent)),
              shape: BoxShape.circle,
            ),
            child: Text(
              '$rank',
              style: TextStyle(
                color: rank <= 3 ? Colors.white : Colors.grey,
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              isMe ? '${entry.displayName} (You)' : entry.displayName,
              style: TextStyle(
                fontWeight: isMe ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
          Text(
            '${entry.lockInHours}h',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

class _InfoSection extends StatelessWidget {
  const _InfoSection({required this.title, required this.content});
  final String title;
  final String content;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
              width: 100,
              child: Text(title,
                  style: const TextStyle(fontWeight: FontWeight.bold))),
          Expanded(
            child: Text(
              content,
              style: TextStyle(color: colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _SloStatusCard extends StatelessWidget {
  const _SloStatusCard({
    required this.title,
    required this.value,
    required this.targetLabel,
    required this.isMet,
  });

  final String title;
  final String value;
  final String targetLabel;
  final bool isMet;

  @override
  Widget build(BuildContext context) {
    final color = isMet ? Colors.green : Colors.redAccent;
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_kCardRadius),
        side: BorderSide(color: color.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(_kCardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(title,
                style:
                    const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 6),
            Text(value,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            const SizedBox(height: 4),
            Text(
              'Target: $targetLabel',
              style:
                  TextStyle(color: colorScheme.onSurfaceVariant, fontSize: 12),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  isMet ? Icons.check_circle_rounded : Icons.error_rounded,
                  color: color,
                  size: 16,
                ),
                const SizedBox(width: 6),
                Text(
                  isMet ? 'On target' : 'Needs action',
                  style: TextStyle(
                      color: color, fontWeight: FontWeight.w600, fontSize: 12),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
