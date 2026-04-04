import 'package:flutter/material.dart';

import '../../../../core/services/achievement_service.dart';
import '../../../../core/theme/layout_tokens.dart';
import '../../../../core/widgets/app_surfaces.dart';

class AchievementsScreen extends StatefulWidget {
  const AchievementsScreen({super.key, this.achievementService});

  final AchievementService? achievementService;

  @override
  State<AchievementsScreen> createState() => _AchievementsScreenState();
}

class _AchievementsScreenState extends State<AchievementsScreen> {
  static const double _kBadgeSpacing = 10;
  static const int _categoryChunkSize = 3;

  AchievementSnapshot? _snapshot;
  bool _loading = true;
  String? _selectedCategory;
  int _visibleCategoryCount = _categoryChunkSize;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final service = widget.achievementService ?? AchievementService.instance;
    final snapshot = await service.loadSnapshot();
    await service.markAllUnlockedAsSeen(snapshot: snapshot);
    if (!mounted) {
      return;
    }
    setState(() {
      _snapshot = snapshot;
      _loading = false;
      _visibleCategoryCount = _initialVisibleCategoryCount(snapshot);
      if (_selectedCategory != null &&
          !snapshot.categories.any(
            (category) => category.key == _selectedCategory,
          )) {
        _selectedCategory = null;
      }
    });
  }

  List<AchievementCategorySnapshot> get _visibleCategories {
    final snapshot = _snapshot;
    if (snapshot == null) {
      return const <AchievementCategorySnapshot>[];
    }
    if (_selectedCategory == null) {
      return snapshot.categories
          .take(_visibleCategoryCount)
          .toList(growable: false);
    }
    return snapshot.categories
        .where((category) => category.key == _selectedCategory)
        .toList(growable: false);
  }

  int _initialVisibleCategoryCount(AchievementSnapshot snapshot) {
    return snapshot.categories.length < _categoryChunkSize
        ? snapshot.categories.length
        : _categoryChunkSize;
  }

  void _setSelectedCategory(String? categoryKey) {
    if (_selectedCategory == categoryKey) {
      return;
    }
    final snapshot = _snapshot;
    setState(() {
      _selectedCategory = categoryKey;
      if (categoryKey == null && snapshot != null) {
        _visibleCategoryCount = _initialVisibleCategoryCount(snapshot);
      }
    });
  }

  bool _maybeLoadMoreCategories(ScrollNotification notification) {
    final snapshot = _snapshot;
    if (_loading ||
        snapshot == null ||
        _selectedCategory != null ||
        _visibleCategoryCount >= snapshot.categories.length) {
      return false;
    }
    if (notification.metrics.extentAfter > 420) {
      return false;
    }
    setState(() {
      final nextCount = _visibleCategoryCount + _categoryChunkSize;
      _visibleCategoryCount = nextCount < snapshot.categories.length
          ? nextCount
          : snapshot.categories.length;
    });
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Achievements')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: NotificationListener<ScrollNotification>(
            onNotification: _maybeLoadMoreCategories,
            child: _loading
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: const [
                      SizedBox(height: 180),
                      Center(child: CircularProgressIndicator()),
                    ],
                  )
                : _buildContent(theme, colorScheme),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(ThemeData theme, ColorScheme colorScheme) {
    final snapshot = _snapshot;
    if (snapshot == null || snapshot.totalCount == 0) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          AppPageFrame(
            child: AppSectionCard(
              accentColor: colorScheme.primary,
              child: const Text(
                'No achievement badges were found in the current asset catalog.',
              ),
            ),
          ),
        ],
      );
    }

    final visibleCategories = _visibleCategories;
    final nextBadge = snapshot.nextLockedBadge;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        AppPageFrame(
          padding: EdgeInsets.fromLTRB(
            AppLayoutTokens.pageHorizontalPaddingForWidth(
              MediaQuery.sizeOf(context).width,
            ),
            24,
            AppLayoutTokens.pageHorizontalPaddingForWidth(
              MediaQuery.sizeOf(context).width,
            ),
            28,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppSectionCard(
                accentColor: colorScheme.primary,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppSectionHeader(
                      eyebrow: 'Progress',
                      title:
                          '${snapshot.unlockedCount}/${snapshot.totalCount} unlocked',
                      description: nextBadge == null
                          ? 'Every badge is unlocked.'
                          : 'Next: ${nextBadge.title} (${nextBadge.progressText})',
                      icon: Icons.emoji_events_rounded,
                      accentColor: colorScheme.primary,
                    ),
                    const SizedBox(height: 14),
                    LinearProgressIndicator(
                      value: snapshot.completionRatio,
                      minHeight: 10,
                      borderRadius: BorderRadius.circular(999),
                      backgroundColor: colorScheme.surfaceContainerHighest,
                    ),
                  ],
                ),
              ),
              if (snapshot.categories.length > 1) ...[
                const SizedBox(height: 14),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilterChip(
                          label: const Text('All'),
                          selected: _selectedCategory == null,
                          onSelected: (_) => _setSelectedCategory(null),
                        ),
                      ),
                      ...snapshot.categories.map(
                        (category) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: FilterChip(
                            label: Text(category.label),
                            selected: _selectedCategory == category.key,
                            onSelected: (_) =>
                                _setSelectedCategory(category.key),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              ...visibleCategories.map(
                (category) => Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: _buildCategoryCard(theme, colorScheme, category),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  int _badgeColumnsForWidth(double width) {
    if (width >= 980) {
      return 4;
    }
    if (width >= 700) {
      return 3;
    }
    if (width >= 420) {
      return 2;
    }
    return 1;
  }

  double _badgeWidthFor({required double maxWidth, required int columns}) {
    if (columns <= 1) {
      return maxWidth;
    }
    final totalSpacing = _kBadgeSpacing * (columns - 1);
    return (maxWidth - totalSpacing) / columns;
  }

  Widget _buildCategoryCountPill(
    ThemeData theme,
    ColorScheme colorScheme,
    AchievementCategorySnapshot category,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Text(
        '${category.unlockedCount}/${category.totalCount}',
        style: theme.textTheme.labelLarge?.copyWith(
          color: colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildCategoryCard(
    ThemeData theme,
    ColorScheme colorScheme,
    AchievementCategorySnapshot category,
  ) {
    return AppSectionCard(
      accentColor: colorScheme.secondary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final compactHeader = constraints.maxWidth < 340;
              if (compactHeader) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      category.label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    _buildCategoryCountPill(theme, colorScheme, category),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(
                    child: Text(
                      category.label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  _buildCategoryCountPill(theme, colorScheme, category),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = _badgeColumnsForWidth(constraints.maxWidth);
              final badgeWidth = _badgeWidthFor(
                maxWidth: constraints.maxWidth,
                columns: columns,
              );
              return Wrap(
                spacing: _kBadgeSpacing,
                runSpacing: _kBadgeSpacing,
                children: [
                  for (final badge in category.badges)
                    SizedBox(
                      width: badgeWidth,
                      child: _buildBadgeTile(
                        theme,
                        colorScheme,
                        badge,
                        compact: columns == 1,
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildBadgeTile(
    ThemeData theme,
    ColorScheme colorScheme,
    AchievementBadgeSnapshot badge, {
    required bool compact,
  }) {
    final onSurface = colorScheme.onSurface;
    final progressFraction = '${badge.progressCurrent}/${badge.progressTarget}';
    final statusLabel = badge.unlocked ? 'Unlocked' : 'Locked';
    final statusColor = badge.unlocked
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;
    return Material(
      color: badge.unlocked
          ? colorScheme.surfaceContainerLow
          : colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _showBadgeDetails(badge),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final compactTop = compact || constraints.maxWidth < 180;
                  final imageSize = compactTop ? 52.0 : 60.0;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: imageSize,
                        height: imageSize,
                        child: _buildBadgeImage(badge),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(
                            alpha: badge.unlocked ? 0.14 : 0.12,
                          ),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              badge.unlocked
                                  ? Icons.verified_rounded
                                  : Icons.lock_outline_rounded,
                              size: 14,
                              color: statusColor,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              statusLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: statusColor,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              Text(
                progressFraction,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: badge.unlocked
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                badge.title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: badge.unlocked
                      ? onSurface
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                badge.description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: badge.unlocked
                      ? colorScheme.onSurfaceVariant
                      : colorScheme.onSurfaceVariant.withValues(alpha: 0.9),
                ),
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: badge.completionRatio,
                minHeight: 6,
                borderRadius: BorderRadius.circular(999),
                backgroundColor: colorScheme.surfaceContainerHighest,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBadgeImage(AchievementBadgeSnapshot badge) {
    Widget image = Image.asset(
      badge.assetPath,
      fit: BoxFit.contain,
      cacheWidth: 192,
      cacheHeight: 192,
      filterQuality: FilterQuality.low,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) {
        return const Icon(Icons.broken_image_outlined);
      },
    );

    if (!badge.unlocked) {
      image = ColorFiltered(
        colorFilter: const ColorFilter.matrix(_grayscaleColorMatrix),
        child: Opacity(opacity: 0.55, child: image),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        color: Colors.transparent,
        alignment: Alignment.center,
        child: image,
      ),
    );
  }

  Future<void> _showBadgeDetails(AchievementBadgeSnapshot badge) async {
    final progressFraction = '${badge.progressCurrent}/${badge.progressTarget}';
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            16 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 360;
              final imageSize = compact ? 72.0 : 88.0;

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (compact) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: imageSize,
                          height: imageSize,
                          child: _buildBadgeImage(badge),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                badge.title,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                badge.categoryLabel,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ] else ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: imageSize,
                          height: imageSize,
                          child: _buildBadgeImage(badge),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                badge.title,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                badge.categoryLabel,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Icon(
                        badge.unlocked
                            ? Icons.verified_rounded
                            : Icons.lock_outline_rounded,
                        size: 18,
                        color: badge.unlocked
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          badge.unlocked ? 'Unlocked' : 'Locked',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(badge.description, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 10),
                  Text(
                    'Progress: $progressFraction',
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (badge.progressText != progressFraction) ...[
                    const SizedBox(height: 6),
                    Text(
                      badge.progressText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: badge.completionRatio,
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(999),
                    backgroundColor: colorScheme.surfaceContainerHighest,
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

const List<double> _grayscaleColorMatrix = <double>[
  0.2126,
  0.7152,
  0.0722,
  0,
  0,
  0.2126,
  0.7152,
  0.0722,
  0,
  0,
  0.2126,
  0.7152,
  0.0722,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
];
