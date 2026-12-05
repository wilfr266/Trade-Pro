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
import '../../../shared/models/shop_models.dart';
import '../../../shared/providers/clock_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/payment_dialog.dart';
import '../../../shared/widgets/sync_indicators.dart';
import '../../orders/application/order_rows.dart';
import '../../orders/domain/order_board.dart';
import '../../orders/presentation/orders_page.dart';
import '../../sales/application/sale_rows.dart';
import '../../sales/presentation/sale_detail_page.dart';
import '../../sales/presentation/sales_page.dart';
import '../application/customer_summary.dart';
import 'customers_page.dart';

class CustomerDetailPage extends ConsumerWidget {
  const CustomerDetailPage({required this.customerId, super.key});

  final String customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(clockProvider)();
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final customer = snapshot.customers[customerId];
        if (customer == null) {
          return const PageLayout(
            title: 'Client',
            backTo: '/clients',
            children: [
              AppEmptyState(
                icon: Icons.search_off,
                title: 'Client introuvable',
                message: 'Ce client n’existe pas sur cette tablette.',
              ),
            ],
          );
        }
        final summary = summarizeCustomer(snapshot, customer);
        final orders = orderRows(snapshot, today, customerId: customer.id);
        final openOrders = orders.where((o) => o.order.isOpen).toList();
        final cancelledOrders = orders
            .where((o) => o.bucket == OrderBucket.cancelled)
            .toList();
        final sales = saleHistory(
          snapshot,
          today,
          period: SalePeriod.all,
          customerId: customer.id,
        );
        final saleIds = {for (final s in sales) s.id};
        final orderIds = {for (final o in orders) o.order.id};
        final payments =
            snapshot.payments
                .where(
                  (p) =>
                      saleIds.contains(p.saleId) ||
                      (p.saleId == null && orderIds.contains(p.orderId)),
                )
                .toList()
              ..sort((a, b) => b.paidAt.compareTo(a.paidAt));
        final received = payments.fold<num>(
          0,
          (sum, p) => sum + (p.isRefund ? -p.amount : p.amount),
        );

        return PageLayout(
          title: customer.name,
          subtitle: customer.phone ?? 'Pas de téléphone',
          backTo: '/clients',
          actions: [
            if (summary.due > 0)
              AppButton(
                key: const ValueKey('customer-pay'),
                label: 'Encaisser',
                icon: Icons.payments_outlined,
                onPressed: () =>
                    _pay(context, ref, customer, summary.due, today),
              ),
            AppButton(
              label: 'Nouvelle commande',
              icon: Icons.add,
              variant: AppButtonVariant.secondary,
              onPressed: () =>
                  context.go('/commandes/nouvelle?client=${customer.id}'),
            ),
            AppButton(
              key: const ValueKey('customer-edit'),
              label: 'Modifier',
              icon: Icons.edit_outlined,
              variant: AppButtonVariant.secondary,
              onPressed: () => context.go('/clients/${customer.id}/modifier'),
            ),
          ],
          children: [
            AppCard(
              child: Row(
                children: [
                  const Icon(Icons.person_outline, size: 32),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (customer.notes != null) Text(customer.notes!),
                        Text(
                          summary.lastActivity == null
                              ? 'Aucune activité'
                              : 'Dernière activité : ${AppFormat.dateTime(summary.lastActivity!)}',
                          style: const TextStyle(color: AppColors.textMuted),
                        ),
                        PendingBadge(state: customer.syncState),
                      ],
                    ),
                  ),
                  ContactButtons(
                    customer: customer,
                    due: summary.due,
                    shopName: snapshot.settings.businessName,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            AppResponsiveGrid(
              children: [
                AppMetricCard(
                  label: 'Total des achats',
                  value: AppFormat.money(summary.purchases),
                  icon: Icons.shopping_bag_outlined,
                  caption: '${summary.salesCount} achat(s)',
                ),
                AppMetricCard(
                  label: 'Paiements reçus',
                  value: AppFormat.money(received),
                  icon: Icons.payments_outlined,
                  tone: AppTone.success,
                  caption: 'Avances comprises',
                ),
                AppMetricCard(
                  key: const ValueKey('customer-due'),
                  label: 'Restant dû',
                  value: AppFormat.money(summary.due),
                  icon: Icons.account_balance_wallet_outlined,
                  tone: summary.due > 0 ? AppTone.danger : AppTone.success,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            AppSectionHeader(
              title: 'Commandes en cours (${openOrders.length})',
            ),
            _OrderList(rows: openOrders, empty: 'Aucune commande en cours.'),
            const SizedBox(height: AppSpacing.lg),
            AppSectionHeader(title: 'Historique des achats (${sales.length})'),
            if (sales.isEmpty)
              const AppCard(child: Text('Aucun achat.'))
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [
                    for (final sale in sales.take(50))
                      SaleTile(sale: sale, snapshot: snapshot),
                  ],
                ),
              ),
            const SizedBox(height: AppSpacing.lg),
            AppSectionHeader(
              title: 'Historique des paiements (${payments.length})',
            ),
            PaymentsCard(payments: payments),
            if (cancelledOrders.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              AppSectionHeader(
                title: 'Commandes annulées (${cancelledOrders.length})',
              ),
              _OrderList(rows: cancelledOrders, empty: ''),
            ],
          ],
        );
      },
    );
  }

  Future<void> _pay(
    BuildContext context,
    WidgetRef ref,
    Customer customer,
    num due,
    DateTime today,
  ) async {
    final input = await showPaymentDialog(
      context,
      title: 'Paiement de ${customer.name}',
      maxAmount: due,
      today: today,
    );
    if (input == null || !context.mounted) return;
    await submitOperation(
      context,
      ref,
      BusinessOperations.customerPayment(
        customerId: customer.id,
        amount: input.amount,
        method: input.method,
        paidAt: input.paidAt,
        reference: input.reference,
        notes: input.notes,
      ),
      successMessage:
          'Paiement enregistré (ventes les plus anciennes d’abord).',
    );
  }
}

class _OrderList extends StatelessWidget {
  const _OrderList({required this.rows, required this.empty});

  final List<OrderRow> rows;
  final String empty;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return AppCard(child: Text(empty));
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        children: [
          for (final row in rows)
            ListTile(
              onTap: () => context.go('/commandes/${row.order.id}'),
              title: Text(row.order.documentNumber ?? 'Référence en attente'),
              subtitle: Text(
                row.order.dueDate == null
                    ? 'Sans date de livraison'
                    : 'Livraison ${AppFormat.date(row.order.dueDate!)}',
              ),
              trailing: Wrap(
                spacing: AppSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  AppBadge(
                    label: orderStatusLabel(row.status),
                    tone: orderTone(row.bucket),
                  ),
                  Text(AppFormat.money(row.order.totalAmount)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
