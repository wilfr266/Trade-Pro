import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../features/dashboard/application/dashboard_summary.dart';

/// Histogramme vertical sans dépendance externe. Une seconde série
/// facultative (valeur `secondary`) est dessinée à côté de la première.
/// Toutes les valeurs proviennent des calculs existants.
class AppBarChart extends StatelessWidget {
  const AppBarChart({
    required this.points,
    required this.format,
    this.tone = AppTone.brand,
    this.secondaryTone,
    this.legend,
    this.highlightLast = true,
    this.height = 168,
    this.emptyMessage = 'Pas encore de données sur cette période.',
    super.key,
  });

  final List<ChartPoint> points;
  final String Function(num value) format;
  final AppTone tone;
  final AppTone? secondaryTone;

  /// Libellés des deux séries.
  final (String, String)? legend;
  final bool highlightLast;
  final double height;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSecondary = secondaryTone != null;
    final maximum = points.fold<num>(0, (max, point) {
      final value = hasSecondary && (point.secondary ?? 0) > point.value
          ? point.secondary!
          : point.value;
      return value > max ? value : max;
    });
    if (points.isEmpty || maximum <= 0) {
      return _ChartEmpty(height: height, message: emptyMessage);
    }
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: AppColors.textMuted,
      fontSize: 11,
    );

    Widget bar(num value, Color color, double maxHeight) => Container(
      height: (value / maximum * maxHeight).clamp(value > 0 ? 3 : 0, maxHeight),
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
      ),
    );

    return Semantics(
      label: [
        for (final point in points)
          '${point.caption ?? point.label} : ${format(point.value)}'
              '${hasSecondary ? ' / ${format(point.secondary ?? 0)}' : ''}',
      ].join(' ; '),
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (legend != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Wrap(
                spacing: AppSpacing.md,
                children: [
                  _LegendDot(color: tone.accent, label: legend!.$1),
                  if (hasSecondary)
                    _LegendDot(color: secondaryTone!.accent, label: legend!.$2),
                ],
              ),
            ),
          Text('max. ${format(maximum)}', style: labelStyle),
          const SizedBox(height: 4),
          SizedBox(
            height: height,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxHeight = constraints.maxHeight - 22;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final (index, point) in points.indexed)
                      Expanded(
                        child: Tooltip(
                          message:
                              '${point.caption ?? point.label}\n'
                              '${format(point.value)}'
                              '${hasSecondary ? ' · ${format(point.secondary ?? 0)}' : ''}',
                          triggerMode: TooltipTriggerMode.tap,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Expanded(
                                      child: bar(
                                        point.value,
                                        !highlightLast ||
                                                index == points.length - 1
                                            ? tone.accent
                                            : tone.accent.withValues(
                                                alpha: 0.45,
                                              ),
                                        maxHeight,
                                      ),
                                    ),
                                    if (hasSecondary) ...[
                                      const SizedBox(width: 2),
                                      Expanded(
                                        child: bar(
                                          point.secondary ?? 0,
                                          secondaryTone!.accent,
                                          maxHeight,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 6),
                                SizedBox(
                                  height: 16,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(point.label, style: labelStyle),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          const Divider(height: 1),
        ],
      ),
    );
  }
}

/// Barres horizontales classées (répartition, palmarès).
class AppRankedBars extends StatelessWidget {
  const AppRankedBars({
    required this.points,
    required this.format,
    this.tone = AppTone.teal,
    this.emptyMessage = 'Pas encore de données.',
    super.key,
  });

  final List<ChartPoint> points;
  final String Function(num value) format;
  final AppTone tone;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maximum = points.fold<num>(
      0,
      (max, point) => point.value > max ? point.value : max,
    );
    if (points.isEmpty || maximum <= 0) {
      return _ChartEmpty(height: 120, message: emptyMessage);
    }
    return Column(
      children: [
        for (final point in points)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Semantics(
              label:
                  '${point.label} : ${format(point.value)}'
                  '${point.caption == null ? '' : ', ${point.caption}'}',
              excludeSemantics: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          point.label,
                          style: theme.textTheme.bodyMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        format(point.value),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: AppColors.navy,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (point.value / maximum).toDouble(),
                            minHeight: 8,
                            color: tone.accent,
                            backgroundColor: AppColors.surfaceMuted,
                          ),
                        ),
                      ),
                      if (point.caption != null) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Text(
                          point.caption!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
      ],
    );
  }
}

class _ChartEmpty extends StatelessWidget {
  const _ChartEmpty({required this.height, required this.message});

  final double height;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppSpacing.radius),
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.bar_chart_rounded, color: AppColors.textSubtle),
          const SizedBox(height: AppSpacing.xs),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}
