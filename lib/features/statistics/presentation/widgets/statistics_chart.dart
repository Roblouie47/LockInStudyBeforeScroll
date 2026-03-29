import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

class StatisticBarChart extends StatelessWidget {
  const StatisticBarChart({
    super.key,
    required this.spots,
    required this.color,
    required this.title,
    this.xAxisLabels = const <String>[],
    this.yAxisLabel,
  });

  final List<FlSpot> spots;
  final Color color;
  final String title;
  final List<String> xAxisLabels;
  final String Function(double)? yAxisLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$title bar chart',
      child: AspectRatio(
        aspectRatio: 1.7,
        child: Padding(
          padding: const EdgeInsets.only(left: 4, right: 10, top: 8, bottom: 4),
          child: BarChart(_mainData(context)),
        ),
      ),
    );
  }

  BarChartData _mainData(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final labelColor = scheme.onSurfaceVariant;
    final gridColor = scheme.outlineVariant.withValues(alpha: 0.4);
    final tooltipColor = scheme.surfaceContainerHighest;

    if (spots.isEmpty) {
      return BarChartData(
        gridData: const FlGridData(show: false),
        titlesData: const FlTitlesData(show: false),
        borderData: FlBorderData(show: false),
        barGroups: const <BarChartGroupData>[],
        minY: 0,
        maxY: 1,
      );
    }

    final maxValue = spots
        .map((spot) => spot.y)
        .reduce((a, b) => a > b ? a : b);
    final chartMaxY = maxValue <= 0
        ? 1.0
        : (maxValue * 1.2).clamp(1.0, 999999.0);
    final interval = chartMaxY <= 4 ? 1.0 : chartMaxY / 4;

    return BarChartData(
      alignment: BarChartAlignment.spaceAround,
      minY: 0,
      maxY: chartMaxY,
      groupsSpace: 12,
      barTouchData: BarTouchData(
        enabled: true,
        touchTooltipData: BarTouchTooltipData(
          getTooltipColor: (_) => tooltipColor,
          getTooltipItem: (group, groupIndex, rod, rodIndex) {
            final value = rod.toY;
            final label = group.x >= 0 && group.x < xAxisLabels.length
                ? xAxisLabels[group.x]
                : 'Day ${group.x + 1}';
            final valueLabel =
                yAxisLabel?.call(value) ?? value.toInt().toString();
            return BarTooltipItem(
              '$label\n$valueLabel',
              TextStyle(
                color: scheme.onSurface,
                fontWeight: FontWeight.w700,
                height: 1.3,
              ),
            );
          },
        ),
      ),
      gridData: FlGridData(
        show: true,
        drawVerticalLine: false,
        horizontalInterval: interval,
        getDrawingHorizontalLine: (_) {
          return FlLine(color: gridColor, strokeWidth: 1);
        },
      ),
      borderData: FlBorderData(show: false),
      titlesData: FlTitlesData(
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: const AxisTitles(
          sideTitles: SideTitles(showTitles: false),
        ),
        leftTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 34,
            interval: interval,
            getTitlesWidget: (value, meta) {
              final label = yAxisLabel?.call(value) ?? value.toInt().toString();
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: labelColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              );
            },
          ),
        ),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 28,
            getTitlesWidget: (value, meta) {
              final index = value.toInt();
              final label = index >= 0 && index < xAxisLabels.length
                  ? xAxisLabels[index]
                  : '';
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: labelColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              );
            },
          ),
        ),
      ),
      barGroups: spots
          .map((spot) {
            final x = spot.x.toInt();
            return BarChartGroupData(
              x: x,
              barsSpace: 0,
              barRods: [
                BarChartRodData(
                  toY: spot.y,
                  width: 18,
                  color: color,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(8),
                  ),
                  backDrawRodData: BackgroundBarChartRodData(
                    show: true,
                    toY: chartMaxY,
                    color: scheme.surfaceContainerHighest,
                  ),
                ),
              ],
            );
          })
          .toList(growable: false),
    );
  }
}
