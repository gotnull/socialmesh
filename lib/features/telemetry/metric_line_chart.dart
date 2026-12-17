// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../core/layout/adaptive_layout.dart';
import '../../core/theme.dart';
import '../../core/widgets/chart_legend_header.dart';
import '../../core/widgets/time_series_axis.dart';
import 'metric_chart_tooltip.dart';

/// Line series styling shared by every telemetry chart.
LineChartBarData metricLineBar(List<FlSpot> spots, Color color, bool showArea) {
  return LineChartBarData(
    spots: spots,
    isCurved: false,
    color: color,
    barWidth: 2.5,
    isStrokeCapRound: true,
    dotData: FlDotData(
      show: spots.length < 30,
      getDotPainter: (_, _, _, _) => FlDotCirclePainter(
        radius: 2,
        color: Colors.white,
        strokeWidth: 1.5,
        strokeColor: color,
      ),
    ),
    belowBarData: showArea
        ? BarAreaData(
            show: true,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color.withValues(alpha: 0.2),
                color.withValues(alpha: 0),
              ],
            ),
          )
        : BarAreaData(show: false),
  );
}

/// One telemetry metric over time.
class MetricSeries {
  const MetricSeries({
    required this.label,
    required this.color,
    required this.spots,
    required this.formatAxis,
    required this.formatTooltip,
    this.percent = false,
  });

  /// Names the metric above its chart in a [MetricChartGrid].
  final String label;
  final Color color;

  /// x is the sample time in epoch milliseconds ([TimeSeriesAxis.xOf]).
  final List<FlSpot> spots;
  final String Function(double value) formatAxis;
  final String Function(double value) formatTooltip;

  /// A percentage, drawn on a fixed 0 to 100 axis so percentages compare
  /// across charts; other metrics get an axis fitted to their readings.
  final bool percent;
}

/// One metric on its own value axis, 200 points tall.
class MetricLineChart extends StatelessWidget {
  const MetricLineChart({
    super.key,
    required this.series,
    required this.xDomain,
    this.padding = const EdgeInsets.fromLTRB(
      AppTheme.spacing16,
      AppTheme.spacing8,
      AppTheme.spacing16,
      0,
    ),
  });

  final MetricSeries series;
  final ({double minX, double maxX}) xDomain;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final spots = series.spots;
    final double axisMin;
    final double axisMax;
    if (series.percent) {
      axisMin = 0;
      axisMax = 100;
    } else {
      final yMin = spots.map((s) => s.y).reduce(math.min);
      final yMax = spots.map((s) => s.y).reduce(math.max);
      // Pad the axis a little so peaks and valleys don't hug the edges.
      final range = yMax - yMin;
      final pad = range == 0 ? math.max(yMax.abs() * 0.05, 1.0) : range * 0.15;
      axisMin = yMin - pad;
      axisMax = yMax + pad;
    }
    final axisRange = axisMax - axisMin;
    final interval = axisRange <= 0 ? 1.0 : axisRange / 4;

    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 200,
            child: LineChart(
              LineChartData(
                minX: xDomain.minX,
                maxX: xDomain.maxX,
                minY: axisMin,
                maxY: axisMax,
                lineBarsData: [metricLineBar(spots, series.color, true)],
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: interval,
                  getDrawingHorizontalLine: (_) => FlLine(
                    color: context.border.withValues(alpha: 0.3),
                    strokeWidth: 1,
                  ),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: TimeSeriesAxis.topHeadroom(
                    context,
                    labelFontSize: 10,
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 56,
                      interval: interval,
                      // Fitted bounds are not on the interval grid, so
                      // their extra labels land on top of the nearest tick.
                      minIncluded: series.percent,
                      maxIncluded: series.percent,
                      getTitlesWidget: (value, _) => Text(
                        series.formatAxis(value),
                        style: TextStyle(
                          fontSize: 10,
                          color: series.color.withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: TimeSeriesAxis.bottomTitles(
                      context,
                      minX: xDomain.minX,
                      maxX: xDomain.maxX,
                      style: TextStyle(
                        fontSize: 10,
                        color: context.textTertiary,
                      ),
                    ),
                  ),
                ),
                lineTouchData: LineTouchData(
                  touchTooltipData: metricTouchTooltipData(
                    context,
                    formatValue: (spot) => series.formatTooltip(spot.y),
                    timestampOf: TimeSeriesAxis.timestampOfSpot,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacing8),
        ],
      ),
    );
  }
}

/// Several metrics side by side, one named chart each, in as many columns
/// as fit. Every chart spans the same time range, so a moment lines up
/// across the charts.
class MetricChartGrid extends StatelessWidget {
  const MetricChartGrid({
    super.key,
    required this.series,
    required this.xDomain,
  });

  final List<MetricSeries> series;
  final ({double minX, double maxX}) xDomain;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = AdaptiveLayout.columnsFor(
          constraints.maxWidth,
          gap: AppTheme.spacing16,
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacing16,
            AppTheme.spacing8,
            AppTheme.spacing16,
            0,
          ),
          child: Column(
            children: [
              for (var row = 0; row < series.length; row += columns)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var c = 0; c < columns; c++) ...[
                      if (c > 0) const SizedBox(width: AppTheme.spacing16),
                      Expanded(
                        child: row + c < series.length
                            ? _cell(series[row + c])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _cell(MetricSeries s) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ChartLegendItem(
        entry: ChartLegendEntry(color: s.color, label: s.label),
      ),
      MetricLineChart(
        series: s,
        xDomain: xDomain,
        padding: const EdgeInsets.only(top: AppTheme.spacing8),
      ),
    ],
  );
}
