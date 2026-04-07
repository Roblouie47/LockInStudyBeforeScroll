import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../core/db/database_helper.dart';
import '../../../../core/models/models.dart';
import '../../../../core/models/quiz_type.dart';
import '../../../../core/services/achievement_service.dart';
import '../../../../core/services/quiz_personalization_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/layout_tokens.dart';
import '../../../../core/widgets/app_surfaces.dart';
import '../../../../core/widgets/inline_banner_ad_slot.dart';
import 'achievements_screen.dart';
import 'missing_quiz_screen.dart';
import 'review_notes_screen.dart';

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({
    super.key,
    this.achievementService,
    this.activeTabIndexListenable,
    this.statisticsTabIndex = 4,
  });

  final AchievementService? achievementService;
  final ValueListenable<int>? activeTabIndexListenable;
  final int statisticsTabIndex;

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

const double _kCardRadius = AppLayoutTokens.cardRadius;
const double _kSectionGap = AppLayoutTokens.sectionGap;
const double _kSectionTitleGap = AppLayoutTokens.sectionTitleGap;
const double _kCardPadding = 16;

class _StatisticsScreenState extends State<StatisticsScreen>
    with WidgetsBindingObserver {
  final _db = DatabaseHelper.instance;
  StudyStatModel? _today;
  List<StudyStatModel> _yearToDate = const [];
  List<StudyStatModel> _weekly = const [];
  // Note: _monthly loading removed as unused currently. Can be re-added for scale toggles.
  List<DifficultyAnalyticsModel> _difficultyAnalytics = const [];
  List<QuizTypePerformance> _quizTypePerformance = const [];
  List<WeakTopicPerformance> _weakTopics = const [];
  AchievementSnapshot? _achievementSnapshot;
  int _unseenAchievementCount = 0;
  String? _selectedWeakTopic;
  bool _isStatisticsTabActive = true;
  int _loadGeneration = 0;

  AchievementService get _achievementService =>
      widget.achievementService ?? AchievementService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bindActiveTabListener();
    if (_isStatisticsTabActive) {
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant StatisticsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeTabIndexListenable != widget.activeTabIndexListenable ||
        oldWidget.statisticsTabIndex != widget.statisticsTabIndex) {
      oldWidget.activeTabIndexListenable?.removeListener(
        _handleActiveTabChanged,
      );
      _bindActiveTabListener();
    }
  }

  @override
  void dispose() {
    widget.activeTabIndexListenable?.removeListener(_handleActiveTabChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _isStatisticsTabActive) {
      _load();
    }
  }

  void _bindActiveTabListener() {
    final listenable = widget.activeTabIndexListenable;
    if (listenable == null) {
      _isStatisticsTabActive = true;
      return;
    }
    _isStatisticsTabActive = listenable.value == widget.statisticsTabIndex;
    listenable.addListener(_handleActiveTabChanged);
  }

  void _handleActiveTabChanged() {
    final listenable = widget.activeTabIndexListenable;
    if (listenable == null) {
      return;
    }

    final nextIsActive = listenable.value == widget.statisticsTabIndex;
    if (_isStatisticsTabActive == nextIsActive) {
      return;
    }
    _isStatisticsTabActive = nextIsActive;
    if (_isStatisticsTabActive) {
      _load();
    }
  }

  Future<void> _load() async {
    if (!_isStatisticsTabActive) {
      return;
    }
    final daysSinceYearStart = _daysSinceYearStart();
    final loadGeneration = ++_loadGeneration;
    final results = await Future.wait<Object?>([
      _db.getTodayStats(),
      _db.getStudyStatsRange(days: daysSinceYearStart),
      _db.getStudyStatsRange(days: 7),
      _db.getDifficultyAnalytics(),
      QuizPersonalizationService.getPerTypePerformance(),
      QuizPersonalizationService.getWeakTopics(),
      _achievementService.loadSnapshot(),
    ]);
    if (!mounted ||
        !_isStatisticsTabActive ||
        loadGeneration != _loadGeneration) {
      return;
    }
    final stat = results[0] as StudyStatModel?;
    final yearToDateRaw = results[1] as List<StudyStatModel>;
    final weekly = results[2] as List<StudyStatModel>;
    final difficultyAnalytics = results[3] as List<DifficultyAnalyticsModel>;
    final quizTypePerformance = results[4] as List<QuizTypePerformance>;
    final weakTopics = results[5] as List<WeakTopicPerformance>;
    final achievementSnapshot = results[6] as AchievementSnapshot;
    final yearToDate = _statsForCurrentYear(yearToDateRaw);
    final unseenAchievementCount = await _achievementService
        .getUnreadUnlockedCount(snapshot: achievementSnapshot);
    if (!mounted || loadGeneration != _loadGeneration) {
      return;
    }
    setState(() {
      _today = stat;
      _yearToDate = yearToDate;
      _weekly = weekly;
      _difficultyAnalytics = difficultyAnalytics;
      _quizTypePerformance = quizTypePerformance;
      _weakTopics = weakTopics;
      _achievementSnapshot = achievementSnapshot;
      _unseenAchievementCount = unseenAchievementCount;
      if (_selectedWeakTopic != null &&
          !_weakTopics.any((item) => item.topic == _selectedWeakTopic)) {
        _selectedWeakTopic = null;
      }
    });
  }

  int _daysSinceYearStart() {
    final now = DateTime.now();
    final yearStart = DateTime(now.year, 1, 1);
    return now.difference(yearStart).inDays + 1;
  }

  List<StudyStatModel> _statsForCurrentYear(Iterable<StudyStatModel> stats) {
    final year = DateTime.now().year;
    return stats
        .where((stat) {
          final parsed = DateTime.tryParse(stat.dateKey);
          return parsed != null && parsed.year == year;
        })
        .toList(growable: false);
  }

  Color _weakTopicStatusColor(double accuracy) {
    if (accuracy < 0.45) {
      return AppTheme.errorColor;
    }
    if (accuracy < 0.65) {
      return AppTheme.highlightColor;
    }
    return AppTheme.successColor;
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

  Future<void> _openAchievements() async {
    if (!mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            AchievementsScreen(achievementService: _achievementService),
      ),
    );
    if (!mounted) {
      return;
    }
    await _load();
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
          child: SingleChildScrollView(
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
                                                    _openMissingQuiz(item),
                                                icon: const Icon(
                                                  Icons.refresh_rounded,
                                                ),
                                                label: const Text(
                                                  'Practice again',
                                                ),
                                              ),
                                              OutlinedButton.icon(
                                                onPressed: () =>
                                                    _openReviewNotes(item),
                                                icon: const Icon(
                                                  Icons.menu_book_rounded,
                                                ),
                                                label: const Text(
                                                  'Review notes',
                                                ),
                                              ),
                                              TextButton.icon(
                                                onPressed: () =>
                                                    _openWeakTopicActions(item),
                                                icon: const Icon(
                                                  Icons.more_horiz_rounded,
                                                ),
                                                label: const Text('More'),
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

  Widget _buildAchievementsPanel(ThemeData theme, ColorScheme colorScheme) {
    final snapshot = _achievementSnapshot;
    if (snapshot == null) {
      return AppSectionCard(
        accentColor: colorScheme.secondary,
        child: const SizedBox(
          height: 90,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    final next = snapshot.nextLockedBadge;
    return AppSectionCard(
      accentColor: colorScheme.secondary,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(
            AppLayoutTokens.sectionRadius - 2,
          ),
          onTap: _openAchievements,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppSectionHeader(
                eyebrow: 'Achievements',
                title: snapshot.totalCount == 0
                    ? 'No badges found'
                    : '${snapshot.unlockedCount}/${snapshot.totalCount} unlocked',
                description: snapshot.totalCount == 0
                    ? 'No achievement badges were found in the current asset catalog.'
                    : (next == null
                          ? 'Every badge is unlocked.'
                          : 'Next: ${next.title} (${next.progressText})'),
                icon: Icons.emoji_events_rounded,
                accentColor: colorScheme.secondary,
                trailing: _buildAchievementsTrailing(colorScheme),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: snapshot.completionRatio,
                minHeight: 10,
                borderRadius: BorderRadius.circular(999),
                backgroundColor: colorScheme.surfaceContainerHighest,
                color: colorScheme.secondary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAchievementsTrailing(ColorScheme colorScheme) {
    if (_unseenAchievementCount <= 0) {
      return const Icon(Icons.chevron_right_rounded);
    }

    final unreadLabel = _unseenAchievementCount > 99
        ? '99+'
        : '$_unseenAchievementCount';

    return Stack(
      clipBehavior: Clip.none,
      children: [
        const Icon(Icons.chevron_right_rounded),
        Positioned(
          right: -10,
          top: -8,
          child: Semantics(
            label: '$_unseenAchievementCount unread achievements',
            child: Container(
              key: const Key('statistics_achievements_unread_badge'),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
              decoration: BoxDecoration(
                color: colorScheme.error,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: colorScheme.surface, width: 1.2),
              ),
              alignment: Alignment.center,
              child: Text(
                unreadLabel,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colorScheme.onError,
                  fontWeight: FontWeight.w800,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Color _performanceColor(double score) {
    if (score >= 75) {
      return AppTheme.successColor;
    }
    if (score >= 55) {
      return AppTheme.highlightColor;
    }
    return AppTheme.errorColor;
  }

  Color _onAccentColor(Color color) {
    return color.computeLuminance() > 0.45
        ? AppTheme.shade(color, 0.58)
        : Colors.white;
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
    final screenWidth = MediaQuery.sizeOf(context).width;

    final annualQuestions = _yearToDate.fold<int>(
      0,
      (sum, stat) => sum + stat.questionsAnswered,
    );
    final annualBestStreak = _yearToDate.fold<int>(
      0,
      (best, stat) => stat.streak > best ? stat.streak : best,
    );
    final annualSavedSeconds = _yearToDate.fold<int>(
      0,
      (sum, stat) => sum + stat.distractionSecondsPrevented,
    );
    final annualSavedLabel = _formatDurationCompact(annualSavedSeconds);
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
    final pieColors = AppTheme.paletteSequence(colorScheme.brightness);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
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
            child: AppPageFrame(
              padding: EdgeInsets.fromLTRB(
                AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth),
                24,
                AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth),
                28,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const InlineBannerAdSlot(
                    placement: BannerAdPlacement.statisticsTop,
                  ),
                  AppSectionCard(
                    accentColor: colorScheme.primary,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppSectionHeader(
                          eyebrow: 'Overview',
                          title: 'Annual Focus',
                          description:
                              'Track your yearly quiz progress and saved time.',
                          icon: Icons.insights_rounded,
                          accentColor: colorScheme.primary,
                        ),
                        const SizedBox(height: _kSectionTitleGap),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            const spacing = 12.0;
                            final cardWidth =
                                ((constraints.maxWidth - (spacing * 2)) / 3)
                                    .clamp(140.0, 220.0)
                                    .toDouble();
                            final streakColor = annualBestStreak >= 1
                                ? AppTheme.secondaryColor
                                : colorScheme.secondary;
                            final cards = [
                              _StatSummaryCard(
                                title: 'Questions',
                                value: '$annualQuestions',
                                icon: Icons.quiz_rounded,
                                color: colorScheme.primary,
                              ),
                              _StatSummaryCard(
                                title: 'Streak',
                                value: '$annualBestStreak',
                                icon: Icons.local_fire_department_rounded,
                                color: streakColor,
                              ),
                              _StatSummaryCard(
                                title: 'Time Saved',
                                value: annualSavedLabel,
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
                      ],
                    ),
                  ),
                  const SizedBox(height: _kSectionGap),

                  _buildSectionTitle(theme, colorScheme, 'Achievements'),
                  const SizedBox(height: _kSectionTitleGap),
                  _buildAchievementsPanel(theme, colorScheme),
                  const SizedBox(height: _kSectionGap),

                  _buildSectionTitle(theme, colorScheme, 'Quiz vs App Usage'),
                  const SizedBox(height: _kSectionTitleGap),
                  _buildUsageBalanceSection(theme, colorScheme),
                  const SizedBox(height: _kSectionGap),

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
                                    color: _performanceColor(score),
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
                                              final sliceColor =
                                                  pieColors[index %
                                                      pieColors.length];
                                              return PieChartSectionData(
                                                color: sliceColor,
                                                value: item.correct.toDouble(),
                                                title:
                                                    '${percent.toStringAsFixed(0)}%',
                                                radius: 72,
                                                titleStyle: TextStyle(
                                                  color: _onAccentColor(
                                                    sliceColor,
                                                  ),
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
                                                const SizedBox(width: 8),
                                                Flexible(
                                                  child: Text(
                                                    '${percent.toStringAsFixed(1)}% (${item.correct} correct)',
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    textAlign: TextAlign.right,
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      fontSize: 12,
                                                    ),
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
      ),
    );
  }

  Color _getDifficultyColor(String difficulty) {
    switch (difficulty.toLowerCase()) {
      case 'easy':
        return AppTheme.successColor;
      case 'medium':
        return AppTheme.highlightColor;
      case 'hard':
        return AppTheme.errorColor;
      default:
        return AppTheme.infoColor;
    }
  }

  Widget _buildSectionTitle(
    ThemeData theme,
    ColorScheme colorScheme,
    String text,
  ) {
    return Text(
      text,
      style: theme.textTheme.labelLarge?.copyWith(
        color: colorScheme.onSurfaceVariant,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.25,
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 150),
      child: AppSectionCard(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
        accentColor: color,
        backgroundColor: Color.alphaBlend(
          color.withValues(alpha: 0.04),
          colorScheme.surface,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(height: 12),
            Text(
              value,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
          ],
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
              color: theme.colorScheme.surface.withValues(alpha: 0.92),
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
            trackColor: theme.colorScheme.surface.withValues(alpha: 0.82),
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
