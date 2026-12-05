import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../shared/providers/clock_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/widgets/app_charts.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/sync_indicators.dart';
import '../../orders/application/order_rows.dart';
import '../application/dashboard_summary.dart';

final dashboardProvider = Provider<AsyncValue<DashboardSummary>>((ref) {
  final now = ref.watch(clockProvider)();
  return ref
      .watch(shopSnapshotProvider)
      .whenData((snapshot) => buildDashboard(snapshot, now));
});

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppAsyncView(
      value: ref.watch(dashboardProvider),
      onRetry: () => ref.invalidate(shopSnapshotProvider),
      builder: (summary) => PageLayout(
        children: [
          const _QuickActions(),
          const SizedBox(height: AppSpacing.lg),
          _TodaySection(summary: summary),
          const SizedBox(height: AppSpacing.xl),
          LayoutBuilder(
            builder: (context, constraints) {
              final salesChart = AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppSectionHeader(title: 'Ventes — 14 derniers jours'),
                    AppBarChart(
                      points: summary.dailySales,
                      format: AppFormat.money,
                      tone: AppTone.brand,
                    ),
                  ],
                ),
              );
              final cashChart = AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppSectionHeader(title: 'Encaissements & dépenses'),
                    AppBarChart(
                      points: summary.monthlyCash,
                      format: AppFormat.money,
                      tone: AppTone.success,
                      secondaryTone: AppTone.danger,
                      legend: const ('Encaissements', 'Dépenses'),
                    ),
                  ],
                ),
              );
              if (constraints.maxWidth < 900) {
                return Column(
                  children: [
                    salesChart,
                    const SizedBox(height: AppSpacing.lg),
                    cashChart,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: salesChart),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(child: cashChart),
                ],
              );
            },
          ),
          const SizedBox(height: AppSpacing.xl),
          LayoutBuilder(
            builder: (context, constraints) {
              final stockChart = AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppSectionHeader(title: 'Répartition du stock'),
                    AppRankedBars(
                      points: summary.stockByCategory,
                      format: AppFormat.money,
                    ),
                  ],
                ),
              );
              final topProducts = AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppSectionHeader(title: 'Produits les plus vendus'),
                    AppRankedBars(
                      points: summary.topProducts,
                      format: (value) => AppFormat.quantity(value),
                      tone: AppTone.success,
                    ),
                  ],
                ),
              );
              if (constraints.maxWidth < 900) {
                return Column(
                  children: [
                    stockChart,
                    const SizedBox(height: AppSpacing.lg),
                    topProducts,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: stockChart),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(child: topProducts),
                ],
              );
            },
          ),
          const SizedBox(height: AppSpacing.xl),
          LayoutBuilder(
            builder: (context, constraints) {
              final stock = _StockSection(summary: summary);
              final month = _MonthSection(summary: summary);
              if (constraints.maxWidth < 900) {
                return Column(
                  children: [
                    stock,
                    const SizedBox(height: AppSpacing.xl),
                    month,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: stock),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(child: month),
                ],
              );
            },
          ),
          const SizedBox(height: AppSpacing.xl),
          LayoutBuilder(
            builder: (context, constraints) {
              final orders = _OrdersSection(summary: summary);
              final activity = _ActivitySection(summary: summary);
              if (constraints.maxWidth < 900) {
                return Column(
                  children: [
                    orders,
                    const SizedBox(height: AppSpacing.xl),
                    activity,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: orders),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(child: activity),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    const actions = [
      ('Nouvelle vente', Icons.point_of_sale, '/ventes/nouvelle'),
      ('Entrée produits', Icons.move_to_inbox_outlined, '/mouvements/entree'),
      ('Produit', Icons.inventory_2_outlined, '/stock'),
      ('Produit non vendu', Icons.outbox_outlined, '/mouvements/sortie'),
      ('Dépense', Icons.receipt_long_outlined, '/depenses/nouvelle'),
      ('Partager', Icons.share_outlined, '/bilans'),
    ];
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: PopupMenuButton<String>(
        key: const ValueKey('dashboard-actions-menu'),
        tooltip: 'Actions rapides',
        icon: const Icon(Icons.more_vert),
        itemBuilder: (context) => [
          for (final (label, icon, path) in actions)
            PopupMenuItem<String>(
              key: ValueKey('quick-$path'),
              value: path,
              child: Row(
                children: [
                  Icon(icon, color: AppColors.primary),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
        ],
        onSelected: (path) => context.go(path),
      ),
    );
  }
}

class _TodaySection extends StatelessWidget {
  const _TodaySection({required this.summary});

  final DashboardSummary summary;

  @override
  Widget build(BuildContext context) {
    final today = summary.today;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSectionHeader(
          title: 'Aujourd’hui',
          action: AppButton(
            label: 'Détail du jour',
            icon: Icons.chevron_right,
            variant: AppButtonVariant.text,
            onPressed: () => context.go('/bilans/jour'),
          ),
        ),
        AppResponsiveGrid(
          children: [
            AppMetricCard(
              key: const ValueKey('kpi-today-sales'),
              label: 'Ventes du jour',
              value: AppFormat.money(today.revenue),
              icon: Icons.point_of_sale,
              caption: '${today.salesCount} vente(s)',
            ),
            AppMetricCard(
              key: const ValueKey('kpi-today-gross'),
              label: 'Bénéfice brut du jour',
              value: AppFormat.money(today.grossProfit),
              icon: Icons.trending_up,
              tone: AppTone.success,
            ),
            AppMetricCard(
              key: const ValueKey('kpi-today-net'),
              label: 'Bénéfice net estimé',
              value: AppFormat.money(today.netProfit),
              icon: Icons.savings_outlined,
              tone: today.netProfitCents < 0 ? AppTone.danger : AppTone.success,
              caption: 'Après ${AppFormat.money(today.expenses)} de dépenses',
            ),
            AppMetricCard(
              key: const ValueKey('kpi-orders'),
              label: 'Commandes à livrer',
              value: '${summary.ordersToDeliver}',
              icon: Icons.local_shipping_outlined,
              tone: summary.ordersLate.isEmpty ? AppTone.info : AppTone.danger,
              caption: summary.ordersLate.isEmpty
                  ? 'Aujourd’hui'
                  : 'Dont ${summary.ordersLate.length} en retard',
              onTap: () => context.go('/commandes'),
            ),
          ],
        ),
        if (summary.includesPendingOperations) ...[
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Inclut des opérations enregistrées sur la tablette, pas encore '
            'confirmées par le serveur.',
            style: TextStyle(color: AppColors.textMuted),
          ),
        ],
      ],
    );
  }
}

class _StockSection extends StatelessWidget {
  const _StockSection({required this.summary});

  final DashboardSummary summary;

  @override
  Widget build(BuildContext context) {
    final stock = summary.stock;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSectionHeader(
          title: 'Stock',
          action: AppButton(
            label: 'Voir le stock',
            variant: AppButtonVariant.text,
            onPressed: () => context.go('/stock'),
          ),
        ),
        AppCard(
          child: Column(
            children: [
              _FigureLine(
                'Références encore en stock',
                '${stock.activeProducts}',
              ),
              _FigureLine(
                'Quantité nette totale en stock',
                AppFormat.quantity(stock.totalQuantity),
              ),
              _FigureLine(
                'Valeur au coût d’achat',
                AppFormat.money(stock.valueAtCost),
              ),
              _FigureLine(
                'Produits en stock faible',
                '${stock.lowStockProducts}',
                tone: stock.lowStockProducts > 0 ? AppTone.warning : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MonthSection extends StatelessWidget {
  const _MonthSection({required this.summary});

  final DashboardSummary summary;

  @override
  Widget build(BuildContext context) {
    final month = summary.month;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSectionHeader(
          title: 'Ce mois-ci',
          action: AppButton(
            label: 'Bilans',
            variant: AppButtonVariant.text,
            onPressed: () => context.go('/bilans'),
          ),
        ),
        AppCard(
          key: const ValueKey('month-card'),
          child: Column(
            children: [
              _FigureLine('Chiffre d’affaires', AppFormat.money(month.revenue)),
              _FigureLine('Unités vendues', '${summary.monthUnitsSold}'),
              _FigureLine(
                'Références vendues',
                '${summary.monthProductReferencesSold}',
              ),
              _FigureLine(
                'Bénéfice net estimé',
                AppFormat.money(month.netProfit),
                tone: month.netProfitCents < 0
                    ? AppTone.danger
                    : AppTone.success,
              ),
              _FigureLine('Dépenses', AppFormat.money(month.expenses)),
              _FigureLine('Montant encaissé', AppFormat.money(month.cashIn)),
              _FigureLine(
                'Restant dû par les clients',
                AppFormat.money(summary.receivables),
                tone: summary.receivables > 0 ? AppTone.warning : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FigureLine extends StatelessWidget {
  const _FigureLine(this.label, this.value, {this.tone});

  final String label;
  final String value;
  final AppTone? tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: AppColors.textMuted,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Text(
            value,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: tone?.foreground,
            ),
          ),
        ],
      ),
    );
  }
}

class _OrdersSection extends StatelessWidget {
  const _OrdersSection({required this.summary});

  final DashboardSummary summary;

  @override
  Widget build(BuildContext context) {
    final groups = [
      ('En retard', summary.ordersLate, AppTone.danger),
      ('À livrer aujourd’hui', summary.ordersDueToday, AppTone.warning),
      ('Prochaines livraisons', summary.ordersUpcoming, AppTone.info),
    ];
    final hasAny = groups.any((group) => group.$2.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSectionHeader(
          title: 'Commandes à suivre',
          action: AppButton(
            label: 'Toutes',
            variant: AppButtonVariant.text,
            onPressed: () => context.go('/commandes'),
          ),
        ),
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: !hasAny
              ? const Padding(
                  padding: EdgeInsets.all(AppSpacing.md),
                  child: Text('Aucune commande à livrer.'),
                )
              : Column(
                  children: [
                    for (final (label, rows, tone) in groups)
                      for (final row in rows.take(3))
                        _OrderLine(row: row, label: label, tone: tone),
                  ],
                ),
        ),
      ],
    );
  }
}

class _OrderLine extends StatelessWidget {
  const _OrderLine({
    required this.row,
    required this.label,
    required this.tone,
  });

  final OrderRow row;
  final String label;
  final AppTone tone;

  @override
  Widget build(BuildContext context) {
    final due = row.order.dueDate;
    return ListTile(
      title: Text(row.customer?.name ?? 'Client'),
      subtitle: Text(
        [
          if (due != null) AppFormat.date(due),
          AppFormat.money(row.order.totalAmount),
        ].join(' · '),
      ),
      trailing: AppBadge(label: label, tone: tone),
      onTap: () => context.go('/commandes'),
    );
  }
}

class _ActivitySection extends StatelessWidget {
  const _ActivitySection({required this.summary});

  final DashboardSummary summary;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AppSectionHeader(title: 'Activité récente'),
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: summary.recentActivity.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(AppSpacing.md),
                  child: Text('Aucune opération pour le moment.'),
                )
              : Column(
                  children: [
                    for (final entry in summary.recentActivity)
                      ListTile(
                        leading: Icon(
                          _icon(entry.kind),
                          color: _tone(entry.kind).foreground,
                        ),
                        title: Text(entry.title),
                        subtitle: Text(
                          [
                            if (entry.detail != null) entry.detail!,
                            AppFormat.dateTime(entry.date),
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PendingBadge(state: entry.syncState),
                            if (entry.amount != null) ...[
                              const SizedBox(width: AppSpacing.sm),
                              Text(AppFormat.money(entry.amount!)),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  static IconData _icon(ActivityKind kind) => switch (kind) {
    ActivityKind.entry => Icons.south_west,
    ActivityKind.exit => Icons.north_east,
    ActivityKind.sale => Icons.point_of_sale,
    ActivityKind.payment => Icons.payments_outlined,
    ActivityKind.expense => Icons.receipt_long_outlined,
  };

  static AppTone _tone(ActivityKind kind) => switch (kind) {
    ActivityKind.entry => AppTone.success,
    ActivityKind.exit => AppTone.warning,
    ActivityKind.sale => AppTone.brand,
    ActivityKind.payment => AppTone.info,
    ActivityKind.expense => AppTone.danger,
  };
}
