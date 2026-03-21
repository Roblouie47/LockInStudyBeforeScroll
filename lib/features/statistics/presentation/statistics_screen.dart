import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/models/quiz_type.dart';
import '../../../../core/services/community_leaderboard_service.dart';
import '../../../../core/services/quiz_personalization_service.dart';
import '../../../../core/theme/layout_tokens.dart';
import 'missing_quiz_screen.dart';
import 'review_notes_screen.dart';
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

class _StatisticsScreenState extends State<StatisticsScreen>
    with WidgetsBindingObserver {
  final _db = DatabaseHelper.instance;
  StudyStatModel? _today;
  List<StudyStatModel> _weekly = const [];
  // Note: _monthly loading removed as unused currently. Can be re-added for scale toggles.
  List<DifficultyAnalyticsModel> _difficultyAnalytics = const [];
  CommunitySnapshot? _communitySnapshot;
  List<QuizTypePerformance> _quizTypePerformance = const [];
  List<WeakTopicPerformance> _weakTopics = const [];
  String? _selectedWeakTopic;

  ChartMetric _selectedMetric = ChartMetric.questions;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _load();
    }
  }

  Future<void> _load() async {
    final stat = await _db.getTodayStats();
    final weekly = await _db.getStudyStatsRange(days: 7);
    final difficultyAnalytics = await _db.getDifficultyAnalytics();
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
      _quizTypePerformance = quizTypePerformance;
      _weakTopics = weakTopics;
      if (_selectedWeakTopic != null &&
          !_weakTopics.any((item) => item.topic == _selectedWeakTopic)) {
        _selectedWeakTopic = null;
      }
      _communitySnapshot = communitySnapshot;
    });
  }

  Color _weakTopicStatusColor(double accuracy) {
    if (accuracy < 0.45) {
      return Colors.redAccent;
    }
    if (accuracy < 0.65) {
      return Colors.orange;
    }
    return Colors.green;
  }

  String _weakTopicStatusLabel(double accuracy) {
    if (accuracy < 0.45) {
      return 'Weak';
    }
    if (accuracy < 0.65) {
      return 'Improving';
    }
    return 'Stable';
  }

  String _weakTopicGuidance(WeakTopicPerformance topic) {
    final accuracyPercent = (topic.accuracy * 100).toStringAsFixed(0);
    if (topic.accuracy < 0.45) {
      return 'Low score here: $accuracyPercent% over ${topic.attempts} attempts. Review it in short rounds.';
    }
    if (topic.accuracy < 0.65) {
      return 'Improving, but not stable yet: $accuracyPercent% over ${topic.attempts} attempts. Mix review and practice.';
    }
    return 'Improved: $accuracyPercent% over ${topic.attempts} attempts. Keep practicing so it stays strong.';
  }

  Future<void> _openMissingQuiz(WeakTopicPerformance topic) async {
    if (!mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MissingQuizScreen(topicFilter: topic.topic),
      ),
    );
  }

  Future<void> _openReviewNotes(WeakTopicPerformance topic) async {
    if (!mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StatisticsReviewNotesScreen(topic: topic),
      ),
    );
  }

  Future<void> _openWeakTopicActions(WeakTopicPerformance topic) async {
    if (!mounted) {
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(_kCardRadius)),
      ),
      builder: (context) {
        final theme = Theme.of(context);
        final statusColor = _weakTopicStatusColor(topic.accuracy);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        topic.topic,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _weakTopicStatusLabel(topic.accuracy),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: statusColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  _weakTopicGuidance(topic),
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    Future.microtask(() => _openMissingQuiz(topic));
                  },
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Practice again'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    Future.microtask(() => _openReviewNotes(topic));
                  },
                  icon: const Icon(Icons.menu_book_rounded),
                  label: const Text('Review notes'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildWeakTopicsPanel(ThemeData theme, ColorScheme colorScheme) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_kCardRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(_kCardPadding),
        child: Column(
          children: _weakTopics
              .map((item) {
                final accuracy = item.accuracy;
                final accuracyPct = (accuracy * 100).toStringAsFixed(0);
                final selected = _selectedWeakTopic == item.topic;
                final statusColor = _weakTopicStatusColor(accuracy);

                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: selected
                        ? colorScheme.primaryContainer.withValues(alpha: 0.35)
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        setState(() {
                          _selectedWeakTopic = selected ? null : item.topic;
                        });
                      },
                      onLongPress: () => _openWeakTopicActions(item),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item.topic,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Icon(
                                  selected
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: statusColor.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    _weakTopicStatusLabel(accuracy),
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: statusColor,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: LinearProgressIndicator(
                                    value: accuracy,
                                    minHeight: 8,
                                    borderRadius: BorderRadius.circular(999),
                                    color: statusColor,
                                    backgroundColor: colorScheme.outlineVariant
                                        .withValues(alpha: 0.3),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  '$accuracyPct%',
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _WeakMetaPill(
                                  icon: Icons.flag_rounded,
                                  label: '${item.attempts} attempts',
                                ),
                                _WeakMetaPill(
                                  icon: Icons.check_rounded,
                                  label: '${item.correct} correct',
                                ),
                                _WeakMetaPill(
                                  icon: Icons.touch_app_rounded,
                                  label: 'Tap to expand',
                                ),
                              ],
                            ),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 220),
                              switchInCurve: Curves.easeOut,
                              switchOutCurve: Curves.easeIn,
                              child: !selected
                                  ? const SizedBox.shrink()
                                  : Padding(
                                      key: ValueKey(item.topic),
                                      padding: const EdgeInsets.only(top: 10),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _weakTopicGuidance(item),
                                            style: theme.textTheme.bodySmall,
                                          ),
                                          const SizedBox(height: 10),
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 8,
                                            children: [
                                              FilledButton.tonalIcon(
                                                onPressed: () =>
                                                    _openWeakTopicActions(item),
                                                icon: const Icon(
                                                  Icons.play_arrow_rounded,
                                                ),
                                                label: const Text(
                                                  'Open actions',
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              })
              .toList(growable: false),
        ),
      ),
    );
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

  List<StudyStatModel> _buildUsageHistory({int days = 7}) {
    final today = DateTime.now();
    final byDate = {for (final stat in _weekly) stat.dateKey: stat};

    return List<StudyStatModel>.generate(days, (index) {
      final date = today.subtract(Duration(days: days - index - 1));
      final key = _dateKey(date);
      return byDate[key] ??
          StudyStatModel(
            dateKey: key,
            questionsAnswered: 0,
            questionsCorrect: 0,
            distractionSecondsPrevented: 0,
            streak: 0,
          );
    });
  }

  String _dateKey(DateTime date) {
    final year = date.year.toString().padLeft(4, '0');
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  String _dayLabel(String dateKey) {
    final parsed = DateTime.tryParse(dateKey);
    if (parsed == null) {
      return dateKey;
    }
    const labels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return labels[parsed.weekday - 1];
  }

  String _formatDurationCompact(int seconds) {
    if (seconds <= 0) {
      return '0m';
    }
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    if (hours > 0) {
      return '${hours}h ${minutes}m';
    }
    return '${seconds ~/ 60}m';
  }

  int _percentageFor(int part, int total) {
    if (total <= 0 || part <= 0) {
      return 0;
    }
    return ((part / total) * 100).round();
  }

  Widget _buildUsageBalanceSection(ThemeData theme, ColorScheme colorScheme) {
    final usageHistory = _buildUsageHistory();
    final todayUsage =
        _today ??
        StudyStatModel(
          dateKey: _dateKey(DateTime.now()),
          questionsAnswered: 0,
          questionsCorrect: 0,
          distractionSecondsPrevented: 0,
          streak: 0,
        );
    final totalTodaySeconds = todayUsage.totalTrackedUsageSeconds;
    final todayQuizPct = _percentageFor(
      todayUsage.quizSecondsSpent,
      totalTodaySeconds,
    );
    final todayAppPct = _percentageFor(
      todayUsage.targetAppSecondsSpent,
      totalTodaySeconds,
    );

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_kCardRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(_kCardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 360;
                final todayChip = Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Today',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                );

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Daily balance',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                totalTodaySeconds == 0
                                    ? 'Tracking starts after your first unlock quiz.'
                                    : 'Today compares quiz time and unlocked app time.',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        if (!compact) ...[const SizedBox(width: 12), todayChip],
                      ],
                    ),
                    if (compact) ...[const SizedBox(height: 12), todayChip],
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 12.0;
                final compact = constraints.maxWidth < 420;
                final itemWidth = compact
                    ? constraints.maxWidth
                    : (constraints.maxWidth - spacing) / 2;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    SizedBox(
                      width: itemWidth,
                      child: _UsageSplitStat(
                        icon: Icons.quiz_rounded,
                        title: 'Quiz Time',
                        value: _formatDurationCompact(
                          todayUsage.quizSecondsSpent,
                        ),
                        percentageLabel: '$todayQuizPct%',
                        color: colorScheme.primary,
                        backgroundColor: colorScheme.primaryContainer
                            .withValues(alpha: 0.42),
                      ),
                    ),
                    SizedBox(
                      width: itemWidth,
                      child: _UsageSplitStat(
                        icon: Icons.open_in_new_rounded,
                        title: 'App Time',
                        value: _formatDurationCompact(
                          todayUsage.targetAppSecondsSpent,
                        ),
                        percentageLabel: '$todayAppPct%',
                        color: colorScheme.tertiary,
                        backgroundColor: colorScheme.tertiaryContainer
                            .withValues(alpha: 0.48),
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            _UsageBalanceBar(
              quizShare: todayUsage.quizUsageShare,
              appShare: todayUsage.targetAppUsageShare,
              quizColor: colorScheme.primary,
              appColor: colorScheme.tertiary,
              trackColor: colorScheme.surfaceContainerHighest,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                _UsageLegendDot(
                  color: colorScheme.primary,
                  label: 'Quiz answering',
                ),
                _UsageLegendDot(
                  color: colorScheme.tertiary,
                  label: 'Unlocked app usage',
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              'Last 7 days',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 168,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: usageHistory.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final day = usageHistory[index];
                  return _UsageHistoryCard(
                    dayLabel: _dayLabel(day.dateKey),
                    totalLabel: _formatDurationCompact(
                      day.totalTrackedUsageSeconds,
                    ),
                    quizLabel:
                        '${_percentageFor(day.quizSecondsSpent, day.totalTrackedUsageSeconds)}%',
                    appLabel:
                        '${_percentageFor(day.targetAppSecondsSpent, day.totalTrackedUsageSeconds)}%',
                    quizShare: day.quizUsageShare,
                    appShare: day.targetAppUsageShare,
                    quizColor: colorScheme.primary,
                    appColor: colorScheme.tertiary,
                    surfaceColor: colorScheme.surfaceContainerHighest,
                    isToday: day.dateKey == _dateKey(DateTime.now()),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final todayQuestions = _today?.questionsAnswered ?? 0;
    final todayStreak = _today?.streak ?? 0;
    final todayTime = (_today?.distractionSecondsPrevented ?? 0) / 60.0;
    final activeTypePerformance = _quizTypePerformance
        .where((item) => item.attempts > 0)
        .toList(growable: false);
    final quizTypeCorrectShares = activeTypePerformance
        .where((item) => item.correct > 0)
        .toList(growable: false);
    final totalCorrectAnswers = quizTypeCorrectShares.fold<int>(
      0,
      (sum, item) => sum + item.correct,
    );
    const pieColors = <Color>[
      Color(0xFF4CAF50),
      Color(0xFF42A5F5),
      Color(0xFFFFB300),
      Color(0xFFAB47BC),
      Color(0xFF26A69A),
      Color(0xFFEF5350),
      Color(0xFF8D6E63),
      Color(0xFF7E57C2),
    ];

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        title: Text(
          'Statistics',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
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
                    const spacing = 12.0;
                    final cardWidth =
                        ((constraints.maxWidth - (spacing * 2)) / 3)
                            .clamp(140.0, 220.0)
                            .toDouble();
                    final streakColor = todayStreak >= 1
                        ? Colors.redAccent
                        : colorScheme.secondary;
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
                        color: streakColor,
                      ),
                      _StatSummaryCard(
                        title: 'Time Saved',
                        value: '${todayTime.toStringAsFixed(0)}m',
                        icon: Icons.timer_rounded,
                        color: colorScheme.tertiary,
                      ),
                    ];

                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          SizedBox(width: cardWidth, child: cards[0]),
                          const SizedBox(width: spacing),
                          SizedBox(width: cardWidth, child: cards[1]),
                          const SizedBox(width: spacing),
                          SizedBox(width: cardWidth, child: cards[2]),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: _kSectionGap),

                _buildSectionTitle(theme, colorScheme, 'Quiz vs App Usage'),
                const SizedBox(height: _kSectionTitleGap),
                _buildUsageBalanceSection(theme, colorScheme),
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
                        LayoutBuilder(
                          builder: (context, constraints) {
                            const spacing = 8.0;
                            final compact = constraints.maxWidth < 360;
                            final itemWidth = compact
                                ? (constraints.maxWidth - spacing) / 2
                                : (constraints.maxWidth - (spacing * 2)) / 3;
                            return Wrap(
                              spacing: spacing,
                              runSpacing: spacing,
                              children: [
                                SizedBox(
                                  width: itemWidth,
                                  child: _ChartFilterChip(
                                    label: 'Questions',
                                    isSelected:
                                        _selectedMetric ==
                                        ChartMetric.questions,
                                    color: colorScheme.primary,
                                    onTap: () => setState(
                                      () => _selectedMetric =
                                          ChartMetric.questions,
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: itemWidth,
                                  child: _ChartFilterChip(
                                    label: 'Streak',
                                    isSelected:
                                        _selectedMetric == ChartMetric.streak,
                                    color: colorScheme.secondary,
                                    onTap: () => setState(
                                      () =>
                                          _selectedMetric = ChartMetric.streak,
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: compact
                                      ? constraints.maxWidth
                                      : itemWidth,
                                  child: _ChartFilterChip(
                                    label: 'Time Saved',
                                    isSelected:
                                        _selectedMetric == ChartMetric.time,
                                    color: colorScheme.tertiary,
                                    onTap: () => setState(
                                      () => _selectedMetric = ChartMetric.time,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 20),
                        SizedBox(
                          height: 200,
                          child: _weekly.isEmpty
                              ? const Center(
                                  child: Text('Play some quizzes to see data!'),
                                )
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
                    theme,
                    colorScheme,
                    'Community Leaderboard',
                  ),
                  const SizedBox(height: _kSectionTitleGap),
                  _LeaderboardCard(snapshot: _communitySnapshot!),
                  const SizedBox(height: _kSectionGap),
                ],

                // Difficulty Section
                if (_difficultyAnalytics.isNotEmpty) ...[
                  _buildSectionTitle(
                    theme,
                    colorScheme,
                    'Mastery by Difficulty',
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
                        children: _difficultyAnalytics.asMap().entries.map((
                          entry,
                        ) {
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
                                  backgroundColor: theme.dividerColor
                                      .withValues(alpha: 0.2),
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

                if (activeTypePerformance.isNotEmpty) ...[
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
                        children: activeTypePerformance.asMap().entries.map((
                          entry,
                        ) {
                          final index = entry.key;
                          final item = entry.value;
                          final visible = activeTypePerformance.length;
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
                                  backgroundColor: theme.dividerColor
                                      .withValues(alpha: 0.2),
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
                  const SizedBox(height: 12),
                  _buildSectionTitle(
                    theme,
                    colorScheme,
                    'Correct Answers Share by Quiz Type',
                  ),
                  const SizedBox(height: _kSectionTitleGap),
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_kCardRadius),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(_kCardPadding),
                      child: quizTypeCorrectShares.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.symmetric(vertical: 20),
                              child: Center(
                                child: Text(
                                  'Answer more quizzes to see this pie chart.',
                                ),
                              ),
                            )
                          : Column(
                              children: [
                                SizedBox(
                                  height: 220,
                                  child: PieChart(
                                    PieChartData(
                                      centerSpaceRadius: 40,
                                      sectionsSpace: 2,
                                      pieTouchData: PieTouchData(
                                        enabled: false,
                                      ),
                                      sections: quizTypeCorrectShares
                                          .asMap()
                                          .entries
                                          .map((entry) {
                                            final index = entry.key;
                                            final item = entry.value;
                                            final percent =
                                                (item.correct /
                                                    totalCorrectAnswers) *
                                                100;
                                            return PieChartSectionData(
                                              color:
                                                  pieColors[index %
                                                      pieColors.length],
                                              value: item.correct.toDouble(),
                                              title:
                                                  '${percent.toStringAsFixed(0)}%',
                                              radius: 72,
                                              titleStyle: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w700,
                                                fontSize: 12,
                                              ),
                                            );
                                          })
                                          .toList(),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Column(
                                  children: quizTypeCorrectShares
                                      .asMap()
                                      .entries
                                      .map((entry) {
                                        final index = entry.key;
                                        final item = entry.value;
                                        final percent =
                                            (item.correct /
                                                totalCorrectAnswers) *
                                            100;
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 8,
                                          ),
                                          child: Row(
                                            children: [
                                              Container(
                                                width: 12,
                                                height: 12,
                                                decoration: BoxDecoration(
                                                  color:
                                                      pieColors[index %
                                                          pieColors.length],
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  item.type.label,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              Text(
                                                '${percent.toStringAsFixed(1)}% (${item.correct} correct)',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      })
                                      .toList(),
                                ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(height: _kSectionGap),
                ],

                if (_weakTopics.isNotEmpty) ...[
                  _buildSectionTitle(theme, colorScheme, 'Weak Topics'),
                  const SizedBox(height: _kSectionTitleGap),
                  _buildWeakTopicsPanel(theme, colorScheme),
                  const SizedBox(height: _kSectionGap),
                ],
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
    return SizedBox(
      height: 150,
      child: Card(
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
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 20,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                title,
                style: TextStyle(
                  color: colorScheme.onSurfaceVariant,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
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
    return SizedBox(
      height: 38,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Ink(
            decoration: BoxDecoration(
              color: isSelected ? color.withValues(alpha: 0.16) : null,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: isSelected ? color : colorScheme.outlineVariant,
              ),
            ),
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isSelected ? color : colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WeakMetaPill extends StatelessWidget {
  const _WeakMetaPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Text(label, style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _UsageSplitStat extends StatelessWidget {
  const _UsageSplitStat({
    required this.icon,
    required this.title,
    required this.value,
    required this.percentageLabel,
    required this.color,
    required this.backgroundColor,
  });

  final IconData icon;
  final String title;
  final String value;
  final String percentageLabel;
  final Color color;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: Icon(icon, color: color),
          ),
          const SizedBox(height: 12),
          Text(
            value,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(title, style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.64),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              percentageLabel,
              style: theme.textTheme.labelLarge?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UsageBalanceBar extends StatelessWidget {
  const _UsageBalanceBar({
    required this.quizShare,
    required this.appShare,
    required this.quizColor,
    required this.appColor,
    required this.trackColor,
  });

  final double quizShare;
  final double appShare;
  final Color quizColor;
  final Color appColor;
  final Color trackColor;

  @override
  Widget build(BuildContext context) {
    final hasUsage = (quizShare + appShare) > 0;
    final normalizedQuiz = hasUsage
        ? quizShare.clamp(0.0, 1.0).toDouble()
        : 0.0;
    final normalizedApp = hasUsage
        ? appShare.clamp(0.0, (1 - normalizedQuiz).clamp(0.0, 1.0)).toDouble()
        : 0.0;

    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 14,
        child: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: trackColor)),
            if (normalizedQuiz > 0)
              FractionallySizedBox(
                widthFactor: normalizedQuiz,
                alignment: Alignment.centerLeft,
                child: ColoredBox(color: quizColor),
              ),
            if (normalizedApp > 0)
              Align(
                alignment: Alignment.centerRight,
                child: FractionallySizedBox(
                  widthFactor: normalizedApp,
                  alignment: Alignment.centerRight,
                  child: ColoredBox(color: appColor),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _UsageLegendDot extends StatelessWidget {
  const _UsageLegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: theme.textTheme.bodySmall),
      ],
    );
  }
}

class _UsageHistoryCard extends StatelessWidget {
  const _UsageHistoryCard({
    required this.dayLabel,
    required this.totalLabel,
    required this.quizLabel,
    required this.appLabel,
    required this.quizShare,
    required this.appShare,
    required this.quizColor,
    required this.appColor,
    required this.surfaceColor,
    required this.isToday,
  });

  final String dayLabel;
  final String totalLabel;
  final String quizLabel;
  final String appLabel;
  final double quizShare;
  final double appShare;
  final Color quizColor;
  final Color appColor;
  final Color surfaceColor;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 126,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isToday
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.42)
            : surfaceColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isToday
              ? theme.colorScheme.primary.withValues(alpha: 0.25)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            dayLabel,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            totalLabel,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          _UsageBalanceBar(
            quizShare: quizShare,
            appShare: appShare,
            quizColor: quizColor,
            appColor: appColor,
            trackColor: Colors.white.withValues(alpha: 0.85),
          ),
          const SizedBox(height: 10),
          Text(
            'Quiz $quizLabel',
            style: theme.textTheme.bodySmall?.copyWith(
              color: quizColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'App $appLabel',
            style: theme.textTheme.bodySmall?.copyWith(
              color: appColor,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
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
                      const Text(
                        'Your Rank',
                        style: TextStyle(color: Colors.grey, fontSize: 12),
                      ),
                      Text(
                        '#${snapshot.yourRank}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 24,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.fiber_manual_record_rounded,
                        size: 8,
                        color: colorScheme.onTertiaryContainer,
                      ),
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
            ...snapshot.topEntries
                .take(3)
                .map(
                  (e) => _LeaderboardRow(
                    entry: e,
                    rank: snapshot.topEntries.indexOf(e) + 1,
                  ),
                ),
            if (snapshot.yourRank > 3) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('...'),
              ),
              _LeaderboardRow(
                entry: snapshot.yourEntry,
                rank: snapshot.yourRank,
                isMe: true,
              ),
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
