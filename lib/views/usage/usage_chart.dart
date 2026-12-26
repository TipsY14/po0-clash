import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/node_usage.dart';
import 'package:material_ui/material_ui.dart';

String formatUsageBytes(int bytes) {
  final safeBytes = bytes < 0 ? 0 : bytes;
  final show = safeBytes.traffic;
  return '${show.value} ${show.unit}';
}

String formatUsageTimestamp(int unixSeconds, {required String bucket}) {
  if (unixSeconds <= 0) {
    return '-';
  }
  final local = DateTime.fromMillisecondsSinceEpoch(
    unixSeconds * 1000,
    isUtc: true,
  ).toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  if (bucket == 'day') {
    return '${local.year}-$month-$day';
  }
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$month-$day $hour:$minute';
}

String _formatAxisTimestamp(int unixSeconds, {required String bucket}) {
  if (unixSeconds <= 0) {
    return '';
  }
  final local = DateTime.fromMillisecondsSinceEpoch(
    unixSeconds * 1000,
    isUtc: true,
  ).toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  if (bucket == 'day') {
    return '$month-$day';
  }
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

class UsageChart extends StatefulWidget {
  const UsageChart({
    super.key,
    required this.series,
    required this.bucket,
    this.height = 196,
  });

  final List<NodeUsageBucket> series;
  final String bucket;
  final double height;

  @override
  State<UsageChart> createState() => _UsageChartState();
}

class _UsageChartState extends State<UsageChart> {
  int? _selectedIndex;

  @override
  void didUpdateWidget(covariant UsageChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final index = _selectedIndex;
    if (index == null) {
      return;
    }
    if (index >= widget.series.length ||
        oldWidget.series.length != widget.series.length ||
        oldWidget.series[index].ts != widget.series[index].ts) {
      _selectedIndex = null;
    }
  }

  int _hitTestIndex(double dx, double width) {
    final count = widget.series.length;
    if (count == 0 || width <= 0) {
      return -1;
    }
    final raw = (dx / (width / count)).floor();
    return raw.clamp(0, count - 1);
  }

  void _handleTap(TapUpDetails details, double width) {
    final index = _hitTestIndex(details.localPosition.dx, width);
    if (index < 0) {
      return;
    }
    setState(() {
      _selectedIndex = _selectedIndex == index ? null : index;
    });
  }

  void _handleHover(PointerEvent event, double width) {
    final index = _hitTestIndex(event.localPosition.dx, width);
    if (index >= 0 && index != _selectedIndex) {
      setState(() => _selectedIndex = index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final scheme = context.colorScheme;
    final series = widget.series;
    final hasData =
        series.isNotEmpty &&
        series.any((item) => item.total > 0 || item.connections > 0);
    final maxTotal = series.fold<int>(
      0,
      (best, item) => item.total > best ? item.total : best,
    );
    final selectedIndex = _selectedIndex;
    final selectedBucket =
        hasData && selectedIndex != null && selectedIndex < series.length
        ? series[selectedIndex]
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _ChartHeader(
          selectedBucket: selectedBucket,
          bucketType: widget.bucket,
          downloadLabel: appLocalizations.download,
          uploadLabel: appLocalizations.upload,
          totalLabel: appLocalizations.total,
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: widget.height,
          child: !hasData
              ? _EmptyChartBody(
                  message: appLocalizations.usageChartEmpty,
                  gridColor: scheme.outlineVariant.withValues(alpha: 0.45),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    return MouseRegion(
                      onHover: (event) => _handleHover(event, width),
                      onExit: (_) {
                        if (_selectedIndex != null) {
                          setState(() => _selectedIndex = null);
                        }
                      },
                      child: GestureDetector(
                        key: const ValueKey('usage-chart-canvas'),
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (details) => _handleTap(details, width),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _UsageBarPainter(
                                    series: series,
                                    maxTotal: maxTotal,
                                    selectedIndex: selectedIndex,
                                    downloadColor: scheme.primary,
                                    uploadColor: scheme.tertiary,
                                    gridColor: scheme.outlineVariant.withValues(
                                      alpha: 0.45,
                                    ),
                                    highlightColor: scheme.primary.withValues(
                                      alpha: 0.08,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              top: 0,
                              right: 0,
                              child: IgnorePointer(
                                child: Text(
                                  formatUsageBytes(maxTotal),
                                  style: context.textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (hasData) ...[
          const SizedBox(height: 8),
          _ChartAxisLabels(series: series, bucket: widget.bucket),
        ],
      ],
    );
  }
}

class _ChartHeader extends StatelessWidget {
  const _ChartHeader({
    required this.selectedBucket,
    required this.bucketType,
    required this.downloadLabel,
    required this.uploadLabel,
    required this.totalLabel,
  });

  final NodeUsageBucket? selectedBucket;
  final String bucketType;
  final String downloadLabel;
  final String uploadLabel;
  final String totalLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bucket = selectedBucket;
    if (bucket != null) {
      final appLocalizations = context.appLocalizations;
      return DecoratedBox(
        key: const ValueKey('usage-chart-tooltip'),
        decoration: ShapeDecoration(
          color: scheme.surfaceContainerHigh,
          shape: AppShape.small,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                formatUsageTimestamp(bucket.ts, bucket: bucketType),
                style: context.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              _MetricDot(
                color: scheme.primary,
                text: '$downloadLabel ${formatUsageBytes(bucket.down)}',
              ),
              _MetricDot(
                color: scheme.tertiary,
                text: '$uploadLabel ${formatUsageBytes(bucket.up)}',
              ),
              Text(
                '$totalLabel ${formatUsageBytes(bucket.total)}',
                style: context.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                appLocalizations.usageConnectionsShort(bucket.connections),
                style: context.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Wrap(
        spacing: 14,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _MetricDot(color: scheme.primary, text: downloadLabel),
          _MetricDot(color: scheme.tertiary, text: uploadLabel),
        ],
      ),
    );
  }
}

class _MetricDot extends StatelessWidget {
  const _MetricDot({required this.color, required this.text});

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(
          dimension: 8,
          child: DecoratedBox(
            decoration: ShapeDecoration(color: color, shape: AppShape.full),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          text,
          style: context.textTheme.labelSmall?.copyWith(
            color: context.colorScheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _EmptyChartBody extends StatelessWidget {
  const _EmptyChartBody({required this.message, required this.gridColor});

  final String message;
  final Color gridColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _GridOnlyPainter(gridColor: gridColor),
      child: Center(
        child: Text(
          message,
          style: context.textTheme.bodySmall?.copyWith(
            color: context.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _ChartAxisLabels extends StatelessWidget {
  const _ChartAxisLabels({required this.series, required this.bucket});

  final List<NodeUsageBucket> series;
  final String bucket;

  @override
  Widget build(BuildContext context) {
    final style = context.textTheme.labelSmall?.copyWith(
      color: context.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final startLabel = _formatAxisTimestamp(series.first.ts, bucket: bucket);
    final midLabel = series.length >= 3
        ? _formatAxisTimestamp(series[series.length ~/ 2].ts, bucket: bucket)
        : '';
    final endLabel = series.length >= 2
        ? _formatAxisTimestamp(series.last.ts, bucket: bucket)
        : '';

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(startLabel, style: style),
        if (midLabel.isNotEmpty) Text(midLabel, style: style),
        if (endLabel.isNotEmpty) Text(endLabel, style: style),
      ],
    );
  }
}

class _GridOnlyPainter extends CustomPainter {
  const _GridOnlyPainter({required this.gridColor});

  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final fraction in const [0.0, 0.5, 1.0]) {
      final y = size.height * fraction;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GridOnlyPainter oldDelegate) =>
      oldDelegate.gridColor != gridColor;
}

class _UsageBarPainter extends CustomPainter {
  const _UsageBarPainter({
    required this.series,
    required this.maxTotal,
    required this.selectedIndex,
    required this.downloadColor,
    required this.uploadColor,
    required this.gridColor,
    required this.highlightColor,
  });

  final List<NodeUsageBucket> series;
  final int maxTotal;
  final int? selectedIndex;
  final Color downloadColor;
  final Color uploadColor;
  final Color gridColor;
  final Color highlightColor;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    const topPadding = 18.0;
    final chartHeight = math.max(0.0, size.height - topPadding);
    final baselineY = size.height;

    for (final fraction in const [0.0, 0.5, 1.0]) {
      final y = topPadding + chartHeight * fraction;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (series.isEmpty || maxTotal <= 0 || chartHeight <= 0) {
      return;
    }

    final slotWidth = size.width / series.length;
    final barWidth = math.max(2.0, math.min(28.0, slotWidth * 0.66));
    final radius = Radius.circular(
      math.min(AppCorner.extraSmall, barWidth / 2),
    );

    for (var i = 0; i < series.length; i++) {
      final bucket = series[i];
      final slotLeft = i * slotWidth;
      final isSelected = selectedIndex == i;
      final dim = selectedIndex != null && !isSelected;

      if (isSelected) {
        final highlightRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(slotLeft, 0, slotWidth, size.height),
          const Radius.circular(AppCorner.extraSmall),
        );
        canvas.drawRRect(highlightRect, Paint()..color = highlightColor);
      }

      if (bucket.total <= 0) {
        continue;
      }

      final barLeft = slotLeft + (slotWidth - barWidth) / 2;
      final totalHeight = math.max(
        2.0,
        chartHeight * (bucket.total / maxTotal),
      );
      final downRatio = bucket.down / bucket.total;
      final downHeight = totalHeight * downRatio;
      final upHeight = totalHeight - downHeight;

      final downPaint = Paint()
        ..color = dim ? downloadColor.withValues(alpha: 0.4) : downloadColor;
      final upPaint = Paint()
        ..color = dim ? uploadColor.withValues(alpha: 0.4) : uploadColor;

      if (downHeight > 0) {
        final downRect = Rect.fromLTWH(
          barLeft,
          baselineY - downHeight,
          barWidth,
          downHeight,
        );
        if (upHeight <= 0) {
          canvas.drawRRect(
            RRect.fromRectAndCorners(
              downRect,
              topLeft: radius,
              topRight: radius,
            ),
            downPaint,
          );
        } else {
          canvas.drawRect(downRect, downPaint);
        }
      }

      if (upHeight > 0) {
        final upRect = Rect.fromLTWH(
          barLeft,
          baselineY - downHeight - upHeight,
          barWidth,
          upHeight,
        );
        canvas.drawRRect(
          RRect.fromRectAndCorners(upRect, topLeft: radius, topRight: radius),
          upPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _UsageBarPainter oldDelegate) {
    return oldDelegate.series != series ||
        oldDelegate.maxTotal != maxTotal ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.downloadColor != downloadColor ||
        oldDelegate.uploadColor != uploadColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.highlightColor != highlightColor;
  }
}
