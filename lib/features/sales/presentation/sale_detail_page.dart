import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/models/sync_operation.dart';
import '../../../shared/providers/clock_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/payment_dialog.dart';
import '../../../shared/widgets/sync_indicators.dart';
import '../application/sale_rows.dart';
import 'sales_page.dart';

class SaleDetailPage extends ConsumerWidget {
  const SaleDetailPage({required this.saleId, super.key});

  final String saleId;

  /// Une annulation de cette vente est-elle déjà en file ?
  static bool cancellationPending(ShopSnapshot snapshot, String saleId) =>
      snapshot.operations.any(
        (o) =>
            o.operationType == 'sale.cancel' &&
            o.entityId == saleId &&
            (o.status == SyncQueueStatus.pending ||
                o.status == SyncQueueStatus.processing),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(clockProvider)();
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final sale = snapshot.sales[saleId];
        if (sale == null) {
          return const PageLayout(
            title: 'Vente',
            backTo: '/ventes',
            children: [
              AppEmptyState(
                icon: Icons.search_off,
                title: 'Vente introuvable',
                message: 'Cette vente n’existe pas sur cette tablette.',
              ),
            ],
          );
        }
        final customer = snapshot.customers[sale.customerId];
        final payments = paymentsOfSale(snapshot, sale.id);
        final cancelling = cancellationPending(snapshot, sale.id);
        return PageLayout(
          title: sale.documentNumber ?? 'Vente en attente de numéro',
          subtitle: AppFormat.dateTime(sale.saleDate),
          backTo: '/ventes',
          actions: [
            if (sale.isValidated && sale.balanceDue > 0)
              AppButton(
                key: const ValueKey('sale-pay'),
                label: 'Encaisser',
                icon: Icons.payments_outlined,
                onPressed: () => _pay(context, ref, sale, today),
              ),
            if (sale.isValidated && !cancelling)
              AppButton(
                key: const ValueKey('sale-cancel'),
                label: 'Annuler la vente',
                icon: Icons.block,
                variant: AppButtonVariant.secondary,
                onPressed: () => _cancel(context, ref, sale),
              ),
          ],
          children: [
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                AppBadge(label: saleStatusLabel(sale), tone: saleTone(sale)),
                PendingBadge(state: sale.syncState),
                if (cancelling)
                  const AppBadge(
                    label: 'Annulation en attente d’envoi',
                    tone: AppTone.info,
                  ),
                if (sale.orderId != null)
                  ActionChip(
                    label: const Text('Voir la commande'),
                    onPressed: () => context.go('/commandes/${sale.orderId}'),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            AppCard(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.person_outline),
                title: Text(customer?.name ?? 'Client de passage'),
                subtitle: customer?.phone == null
                    ? null
                    : Text(customer!.phone!),
                trailing: customer == null
                    ? null
                    : const Icon(Icons.chevron_right),
                onTap: customer == null
                    ? null
                    : () => context.go('/clients/${customer.id}'),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const AppSectionHeader(title: 'Articles'),
            AppCard(
              key: const ValueKey('sale-items'),
              child: Column(
                children: [
                  for (final item in sale.items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  [
                                    item.productName ?? 'Article',
                                    if (item.variantLabel != null &&
                                        item.variantLabel != 'Standard')
                                      item.variantLabel!,
                                  ].join(' · '),
                                ),
                                Text(
                                  '${AppFormat.quantity(item.quantity)} × ${AppFormat.money(item.unitPrice)} · '
                                  'coût historique ${AppFormat.money(item.unitCost)}',
                                  style: const TextStyle(
                                    color: AppColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(AppFormat.money(item.lineTotal)),
                        ],
                      ),
                    ),
                  const Divider(),
                  _Line('Sous-total', sale.subtotal),
                  if (sale.discountAmount > 0)
                    _Line('Remise', -sale.discountAmount),
                  _Line('Total', sale.totalAmount, strong: true),
                  if (sale.returnedAmount > 0)
                    _Line('Retours', -sale.returnedAmount),
                  _Line('Encaissé', sale.paidAmount),
                  _Line(
                    'Reste à payer',
                    sale.balanceDue,
                    strong: true,
                    valueKey: 'sale-balance',
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const AppSectionHeader(title: 'Paiements'),
            PaymentsCard(payments: payments),
          ],
        );
      },
    );
  }

  Future<void> _pay(
    BuildContext context,
    WidgetRef ref,
    Sale sale,
    DateTime today,
  ) async {
    final input = await showPaymentDialog(
      context,
      title: 'Encaisser',
      maxAmount: sale.balanceDue,
      today: today,
    );
    if (input == null || !context.mounted) return;
    await submitOperation(
      context,
      ref,
      BusinessOperations.recordPayment(
        documentType: 'sale',
        documentId: sale.id,
        amount: input.amount,
        method: input.method,
        paidAt: input.paidAt,
        reference: input.reference,
        notes: input.notes,
      ),
      successMessage: 'Paiement enregistré.',
    );
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref, Sale sale) async {
    final result = await showDialog<(String, PaymentMethod)>(
      context: context,
      builder: (context) => _CancelSaleDialog(sale: sale),
    );
    if (result == null || !context.mounted) return;
    await submitOperation(
      context,
      ref,
      BusinessOperations.cancelSale(
        saleId: sale.id,
        reason: result.$1,
        refundMethod: result.$2,
      ),
      successMessage: 'Annulation enregistrée.',
    );
  }
}

class _CancelSaleDialog extends StatefulWidget {
  const _CancelSaleDialog({required this.sale});

  final Sale sale;

  @override
  State<_CancelSaleDialog> createState() => _CancelSaleDialogState();
}

class _CancelSaleDialogState extends State<_CancelSaleDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();
  PaymentMethod _method = PaymentMethod.cash;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sale = widget.sale;
    return AppDialog(
      title: 'Annuler la vente ?',
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            const Text(
              'La vente est conservée avec le statut « Annulée » et sort du '
              'chiffre d’affaires. Les articles non retournés reviennent en '
              'stock à leur coût historique.',
            ),
            if (sale.paidAmount > 0) ...[
              Text(
                'Remboursement au client : ${AppFormat.money(sale.paidAmount)} '
                '(enregistré à la date d’aujourd’hui).',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              AppDropdown<PaymentMethod>(
                label: 'Mode de remboursement',
                value: _method,
                items: [
                  for (final method in PaymentMethod.values)
                    AppDropdownItem(method, paymentMethodLabel(method)),
                ],
                onChanged: (value) =>
                    setState(() => _method = value ?? PaymentMethod.cash),
              ),
            ],
            AppTextField(
              key: const ValueKey('cancel-reason'),
              label: 'Motif',
              controller: _reason,
              isRequired: true,
              hint: 'Ex. : erreur de saisie',
            ),
          ],
        ),
      ),
      actions: [
        AppButton(
          label: 'Retour',
          variant: AppButtonVariant.text,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppButton(
          key: const ValueKey('cancel-confirm'),
          label: 'Annuler la vente',
          variant: AppButtonVariant.danger,
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;
            Navigator.of(context).pop((_reason.text.trim(), _method));
          },
        ),
      ],
    );
  }
}

/// Liste des encaissements et remboursements, à leur date réelle.
class PaymentsCard extends StatelessWidget {
  const PaymentsCard({required this.payments, super.key});

  final List<Payment> payments;

  @override
  Widget build(BuildContext context) {
    if (payments.isEmpty) {
      return const AppCard(child: Text('Aucun paiement enregistré.'));
    }
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        children: [
          for (final payment in payments)
            ListTile(
              leading: Icon(
                payment.isRefund ? Icons.undo : Icons.payments_outlined,
                color: payment.isRefund ? AppColors.danger : AppColors.success,
              ),
              title: Text(payment.isRefund ? 'Remboursement' : 'Paiement reçu'),
              subtitle: Text(
                [
                  AppFormat.dateTime(payment.paidAt),
                  paymentMethodCodeLabel(payment.method),
                  ?payment.reference,
                  ?payment.notes,
                ].join(' · '),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PendingBadge(state: payment.syncState),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    AppFormat.money(
                      payment.isRefund ? -payment.amount : payment.amount,
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.amount, {this.strong = false, this.valueKey});

  final String label;
  final num amount;
  final bool strong;
  final String? valueKey;

  @override
  Widget build(BuildContext context) {
    final style = strong
        ? const TextStyle(fontWeight: FontWeight.w700)
        : const TextStyle(color: AppColors.textMuted);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(
            AppFormat.money(amount == 0 ? 0 : amount),
            key: valueKey == null ? null : ValueKey<String>(valueKey!),
            style: style.copyWith(color: AppColors.text),
          ),
        ],
      ),
    );
  }
}
