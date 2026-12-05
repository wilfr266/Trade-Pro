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
import '../../../shared/providers/clock_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/sync_indicators.dart';
import '../application/order_rows.dart';
import '../domain/order_board.dart';

/// Filtres : `null` = toutes.
const _filters = <(OrderBucket?, String)>[
  (null, 'Toutes'),
  (OrderBucket.today, 'Aujourd’hui'),
  (OrderBucket.late, 'En retard'),
  (OrderBucket.upcoming, 'À venir'),
  (OrderBucket.delivered, 'Livrées'),
  (OrderBucket.cancelled, 'Annulées'),
];

AppTone orderTone(OrderBucket bucket) => switch (bucket) {
  OrderBucket.late => AppTone.danger,
  OrderBucket.today => AppTone.warning,
  OrderBucket.delivered => AppTone.success,
  OrderBucket.cancelled => AppTone.neutral,
  OrderBucket.upcoming => AppTone.info,
};

class OrdersPage extends ConsumerStatefulWidget {
  const OrdersPage({super.key});

  @override
  ConsumerState<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends ConsumerState<OrdersPage> {
  OrderBucket? _bucket = OrderBucket.today;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(clockProvider)();
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final counts = {
          for (final (bucket, _) in _filters)
            bucket: orderRows(snapshot, today, bucket: bucket).length,
        };
        final rows = orderRows(snapshot, today, bucket: _bucket, query: _query);
        return PageLayout(
          title: 'Commandes',
          actions: [
            AppButton(
              key: const ValueKey('new-order'),
              label: 'Nouvelle commande',
              icon: Icons.add,
              onPressed: () => context.go('/commandes/nouvelle'),
            ),
          ],
          children: [
            AppSearchField(
              hint: 'Référence, client ou téléphone',
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final (bucket, label) in _filters)
                  ChoiceChip(
                    key: ValueKey('order-filter-${bucket?.name ?? 'all'}'),
                    label: Text('$label (${counts[bucket]})'),
                    selected: _bucket == bucket,
                    onSelected: (_) => setState(() => _bucket = bucket),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            if (rows.isEmpty)
              const AppEmptyState(
                icon: Icons.local_shipping_outlined,
                title: 'Aucune commande',
                message: 'Aucune commande ne correspond à ces critères.',
              )
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [for (final row in rows) _OrderTile(row: row)],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({required this.row});

  final OrderRow row;

  @override
  Widget build(BuildContext context) {
    final order = row.order;
    final due = order.dueDate;
    return ListTile(
      key: ValueKey('order-${order.id}'),
      onTap: () => context.go('/commandes/${order.id}'),
      title: Row(
        children: [
          Flexible(
            child: Text(
              '${order.documentNumber ?? 'Référence en attente'} · ${row.customer?.name ?? 'Client'}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          PendingBadge(state: order.syncState),
        ],
      ),
      subtitle: Text(
        [
          [
            ?row.customer?.phone,
            if (order.orderDate != null)
              'Créée le ${AppFormat.date(order.orderDate!)}',
            due == null
                ? 'Sans date de livraison'
                : 'Livraison ${AppFormat.date(due)}',
          ].join(' · '),
          'Payé ${AppFormat.money(order.paidAmount)} · Reste ${AppFormat.money(order.balanceDue)}',
        ].join('\n'),
      ),
      isThreeLine: true,
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            AppFormat.money(order.totalAmount),
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.text,
            ),
          ),
          const SizedBox(height: 4),
          AppBadge(
            label: orderStatusLabel(row.status),
            tone: orderTone(row.bucket),
          ),
        ],
      ),
    );
  }
}
