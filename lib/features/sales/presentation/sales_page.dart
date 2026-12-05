import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/providers/clock_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/sync_indicators.dart';
import '../../reports/domain/report_period.dart';
import '../application/sale_rows.dart';

class SalesPage extends ConsumerStatefulWidget {
  const SalesPage({super.key});

  @override
  ConsumerState<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends ConsumerState<SalesPage> {
  SalePeriod _period = SalePeriod.today;
  SaleStatusFilter _status = SaleStatusFilter.all;
  DateTime? _from;
  DateTime? _to;

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(clockProvider)();
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final custom = _from == null
            ? null
            : ReportPeriod(
                _from!,
                _to != null && !_to!.isBefore(_from!) ? _to! : _from!,
              );
        final sales = saleHistory(
          snapshot,
          today,
          period: _period,
          custom: custom,
          status: _status,
        );
        final active = sales.where((s) => !s.isCancelled);
        final total = active.fold<num>(0, (sum, s) => sum + s.totalAmount);
        final paid = active.fold<num>(0, (sum, s) => sum + s.paidAmount);
        return PageLayout(
          title: 'Ventes',
          subtitle:
              '${sales.length} vente(s) · ${AppFormat.money(total)} · '
              'encaissé ${AppFormat.money(paid)}',
          actions: [
            AppButton(
              label: 'Nouvelle vente',
              icon: Icons.add,
              onPressed: () => context.go('/ventes/nouvelle'),
            ),
          ],
          children: [
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final period in SalePeriod.values)
                  ChoiceChip(
                    label: Text(period.label),
                    selected: _period == period,
                    onSelected: (_) => setState(() => _period = period),
                  ),
              ],
            ),
            if (_period == SalePeriod.custom) ...[
              const SizedBox(height: AppSpacing.md),
              AppResponsiveGrid(
                minItemWidth: 240,
                children: [
                  AppDatePicker(
                    label: 'Du',
                    value: _from,
                    lastDate: today,
                    onChanged: (date) => setState(() => _from = date),
                  ),
                  AppDatePicker(
                    label: 'Au',
                    value: _to,
                    lastDate: today,
                    onChanged: (date) => setState(() => _to = date),
                  ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final status in SaleStatusFilter.values)
                  FilterChip(
                    label: Text(status.label),
                    selected: _status == status,
                    onSelected: (_) => setState(() => _status = status),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            if (_period == SalePeriod.custom && custom == null)
              const AppEmptyState(
                icon: Icons.date_range,
                title: 'Choisissez une période',
                message: 'Indiquez au moins la date de début.',
              )
            else if (sales.isEmpty)
              const AppEmptyState(
                icon: Icons.point_of_sale,
                title: 'Aucune vente',
                message: 'Aucune vente ne correspond à ces critères.',
              )
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [
                    for (final sale in sales.take(300))
                      SaleTile(sale: sale, snapshot: snapshot),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

AppTone saleTone(Sale sale) => switch (sale.status) {
  'paid' => AppTone.success,
  'partially_paid' => AppTone.warning,
  'cancelled' => AppTone.neutral,
  _ => sale.balanceDue > 0 ? AppTone.danger : AppTone.success,
};

class SaleTile extends StatelessWidget {
  const SaleTile({required this.sale, required this.snapshot, super.key});

  final Sale sale;
  final ShopSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final customer = snapshot.customers[sale.customerId]?.name;
    final articles = [
      for (final item in sale.items)
        '${AppFormat.quantity(item.quantity)} × ${item.productName ?? 'Article'}'
            '${item.variantLabel == null || item.variantLabel == 'Standard' ? '' : ' (${item.variantLabel})'}',
    ].join(', ');
    return ListTile(
      key: ValueKey('sale-${sale.id}'),
      onTap: () => context.go('/ventes/${sale.id}'),
      title: Row(
        children: [
          Flexible(
            child: Text(
              '${sale.documentNumber ?? 'Vente en attente'} · ${customer ?? 'Client de passage'}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          PendingBadge(state: sale.syncState),
        ],
      ),
      subtitle: Text(
        '${AppFormat.dateTime(sale.saleDate)}\n$articles',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: true,
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            AppFormat.money(sale.totalAmount),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              decoration: sale.isCancelled ? TextDecoration.lineThrough : null,
              color: sale.isCancelled ? AppColors.textMuted : null,
            ),
          ),
          const SizedBox(height: 4),
          AppBadge(
            label: sale.balanceDue > 0
                ? 'Reste ${AppFormat.money(sale.balanceDue)}'
                : saleStatusLabel(sale),
            tone: saleTone(sale),
          ),
        ],
      ),
    );
  }
}
