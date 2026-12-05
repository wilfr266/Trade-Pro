import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// Carte commune : surface blanche, rayon 16, ombre douce et bordure très
/// légère ; cliquable si [onTap].
class AppCard extends StatelessWidget {
  const AppCard({
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(AppSpacing.md),
    this.color,
    this.flat = false,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final Color? color;

  /// Sans ombre (carte imbriquée ou dans une feuille).
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(AppSpacing.radiusLg);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? AppColors.surface,
        borderRadius: shape,
        border: Border.all(color: AppColors.border),
        boxShadow: flat ? null : AppShadows.card,
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Indicateur chiffré : pastille d'icône, libellé, valeur, période et, si
/// une comparaison réelle est disponible, la variation.
class AppMetricCard extends StatelessWidget {
  const AppMetricCard({
    required this.label,
    required this.value,
    this.icon,
    this.tone = AppTone.brand,
    this.caption,
    this.period,
    this.trend,
    this.onTap,
    super.key,
  });

  final String label;
  final String value;
  final IconData? icon;
  final AppTone tone;
  final String? caption;

  /// Période couverte (« Aujourd’hui », « Ce mois »…).
  final String? period;

  /// Variation par rapport à la période précédente, si elle est connue.
  final AppTrend? trend;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trend = this.trend;
    return AppCard(
      onTap: onTap,
      child: Semantics(
        label: ['$label : $value', ?period, ?caption, ?trend?.label].join(', '),
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: tone.background,
                      borderRadius: BorderRadius.circular(AppSpacing.radius),
                    ),
                    child: Icon(icon, size: 22, color: tone.foreground),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: AppColors.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (period != null)
                  Padding(
                    padding: const EdgeInsets.only(left: AppSpacing.xs),
                    child: Text(
                      period!,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: AppColors.textSubtle,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                key: switch (key) {
                  ValueKey<String>(:final value) => ValueKey('$value-value'),
                  _ => null,
                },
                style: theme.textTheme.displaySmall,
              ),
            ),
            if (caption != null || trend != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (trend != null) _TrendChip(trend: trend),
                  if (caption != null)
                    Text(
                      caption!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Variation d'un indicateur entre deux périodes réelles.
class AppTrend {
  const AppTrend({
    required this.current,
    required this.previous,
    this.goodWhenUp = true,
  });

  final num current;
  final num previous;

  /// Vrai si une hausse est favorable (ventes) ; faux pour les dépenses.
  final bool goodWhenUp;

  /// Variation en pourcentage ; null si la période précédente est nulle.
  double? get percent =>
      previous == 0 ? null : (current - previous) / previous.abs() * 100;

  String get label {
    final value = percent;
    if (value == null) return current == 0 ? 'Stable' : 'Nouveau';
    final rounded = value.round();
    if (rounded == 0) return 'Stable';
    return '${rounded > 0 ? '+' : '−'}${rounded.abs()} %';
  }

  AppTone get tone {
    final value = percent;
    if (value == null || value.round() == 0) return AppTone.neutral;
    return (value > 0) == goodWhenUp ? AppTone.success : AppTone.danger;
  }
}

class _TrendChip extends StatelessWidget {
  const _TrendChip({required this.trend});

  final AppTrend trend;

  @override
  Widget build(BuildContext context) {
    final tone = trend.tone;
    final value = trend.percent ?? 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: tone.background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (tone != AppTone.neutral)
            Icon(
              value > 0 ? Icons.arrow_upward : Icons.arrow_downward,
              size: 13,
              color: tone.foreground,
            ),
          Text(
            trend.label,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: tone.foreground),
          ),
        ],
      ),
    );
  }
}

/// Titre de section avec sous-titre et action facultatifs.
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader({
    required this.title,
    this.subtitle,
    this.action,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: AppColors.navy,
                    ),
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
          if (action != null)
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: action,
              ),
            ),
        ],
      ),
    );
  }
}

/// Grille adaptative de cartes : nombre de colonnes selon la largeur.
class AppResponsiveGrid extends StatelessWidget {
  const AppResponsiveGrid({
    required this.children,
    this.minItemWidth = 220,
    this.spacing = AppSpacing.md,
    super.key,
  });

  final List<Widget> children;
  final double minItemWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / minItemWidth).floor().clamp(
          1,
          children.isEmpty ? 1 : children.length,
        );
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}
