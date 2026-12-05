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
import '../../sales/application/sale_rows.dart';
import '../../sales/presentation/sale_detail_page.dart';
import '../application/order_rows.dart';
import '../domain/order_board.dart';
import 'orders_page.dart';

/// Opération de clôture (livraison ou annulation) déjà en file : les actions
/// sont masquées pour éviter une seconde demande.
bool _closingPending(ShopSnapshot snapshot, String orderId) =>
    snapshot.operations.any(
      (o) =>
          (o.operationType == 'order.deliver' ||
              o.operationType == 'order.cancel') &&
          o.entityId == orderId &&
          (o.status == SyncQueueStatus.pending ||
              o.status == SyncQueueStatus.processing),
    );

/// Articles dont le stock projeté est insuffisant pour livrer.
List<String> missingStock(ShopSnapshot snapshot, Order order) {
  final needed = <String, num>{};
  for (final item in order.items) {
    needed[item.variantId] = (needed[item.variantId] ?? 0) + item.quantity;
  }
  return [
    for (final MapEntry(key: variantId, value: quantity) in needed.entries)
      if (snapshot.quantityOfVariant(variantId) < quantity)
        '${snapshot.products[snapshot.variants[variantId]?.productId]?.name ?? 'Article'}'
            '${snapshot.variants[variantId]?.isDefault ?? true ? '' : ' (${snapshot.variants[variantId]!.label})'} : '
            '${AppFormat.quantity(snapshot.quantityOfVariant(variantId))} en stock pour ${AppFormat.quantity(quantity)}',
  ];
}

class OrderDetailPage extends ConsumerWidget {
  const OrderDetailPage({required this.orderId, super.key});

  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(clockProvider)();
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final order = snapshot.orders[orderId];
        if (order == null) {
          return const PageLayout(
            title: 'Commande',
            backTo: '/commandes',
            children: [
              AppEmptyState(
                icon: Icons.search_off,
                title: 'Commande introuvable',
                message: 'Cette commande n’existe pas sur cette tablette.',
              ),
            ],
          );
        }
        final status = parseOrderStatus(order.status);
        final bucket = classifyOrder(
          status: status,
          dueDate: order.dueDate,
          today: today,
        );
        final customer = snapshot.customers[order.customerId];
        final closing = _closingPending(snapshot, order.id);
        final open = order.isOpen && !closing;
        final delivered = order.saleId == null
            ? null
            : snapshot.sales[order.saleId];
        final events = snapshot.orderEvents[order.id] ?? const <OrderEvent>[];

        return PageLayout(
          title: order.documentNumber ?? 'Commande (référence en attente)',
          subtitle: order.orderDate == null
              ? null
              : 'Créée le ${AppFormat.dateTime(order.orderDate!)}',
          backTo: '/commandes',
          actions: [
            if (open && status == OrderStatus.pending)
              AppButton(
                key: const ValueKey('order-confirm'),
                label: 'Confirmer',
                variant: AppButtonVariant.secondary,
                onPressed: () => _setStatus(context, ref, order, 'confirmed'),
              ),
            if (open && status != OrderStatus.ready)
              AppButton(
                key: const ValueKey('order-ready'),
                label: 'Marquer prête',
                variant: AppButtonVariant.secondary,
                onPressed: () => _setStatus(context, ref, order, 'ready'),
              ),
            if (open && order.balanceDue > 0)
              AppButton(
                key: const ValueKey('order-pay'),
                label: 'Encaisser une avance',
                icon: Icons.payments_outlined,
                variant: AppButtonVariant.secondary,
                onPressed: () => _pay(context, ref, order, today),
              ),
            if (open)
              AppButton(
                key: const ValueKey('order-deliver'),
                label: 'Livrer',
                icon: Icons.local_shipping_outlined,
                onPressed: () => _deliver(context, ref, snapshot, order, today),
              ),
            if (open)
              AppButton(
                key: const ValueKey('order-cancel'),
                label: 'Annuler',
                icon: Icons.block,
                variant: AppButtonVariant.text,
                onPressed: () => _cancel(context, ref, order),
              ),
            if (order.saleId != null)
              AppButton(
                label: 'Voir la vente',
                icon: Icons.receipt_long_outlined,
                variant: AppButtonVariant.secondary,
                onPressed: () => context.go('/ventes/${order.saleId}'),
              ),
          ],
          children: [
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                AppBadge(
                  label: orderStatusLabel(status),
                  tone: orderTone(bucket),
                ),
                if (bucket == OrderBucket.late)
                  const AppBadge(label: 'En retard', tone: AppTone.danger),
                PendingBadge(state: order.syncState),
                if (closing)
                  const AppBadge(
                    label: 'Clôture en attente d’envoi',
                    tone: AppTone.info,
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            AppCard(
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.person_outline),
                    title: Text(customer?.name ?? 'Client'),
                    subtitle: customer?.phone == null
                        ? null
                        : Text(customer!.phone!),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: customer == null
                        ? null
                        : () => context.go('/clients/${customer.id}'),
                  ),
                  _Info(
                    'Livraison prévue',
                    order.dueDate == null
                        ? 'Non fixée'
                        : AppFormat.date(order.dueDate!),
                  ),
                  if (delivered != null)
                    _Info('Livrée le', AppFormat.dateTime(delivered.saleDate)),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const AppSectionHeader(title: 'Articles'),
            AppCard(
              key: const ValueKey('order-items'),
              child: Column(
                children: [
                  for (final item in order.items)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${item.productName ?? snapshot.products[item.productId]?.name ?? 'Article'}'
                              '${item.variantLabel == null || item.variantLabel == 'Standard' ? '' : ' · ${item.variantLabel}'}\n'
                              '${AppFormat.quantity(item.quantity)} × ${AppFormat.money(item.unitPrice)}',
                            ),
                          ),
                          Text(AppFormat.money(item.quantity * item.unitPrice)),
                        ],
                      ),
                    ),
                  const Divider(),
                  if (order.discountAmount > 0)
                    _Info('Remise', AppFormat.money(-order.discountAmount)),
                  _Info(
                    'Total',
                    AppFormat.money(order.totalAmount),
                    strong: true,
                  ),
                  _Info('Déjà payé', AppFormat.money(order.paidAmount)),
                  _Info(
                    'Reste à payer',
                    AppFormat.money(order.balanceDue),
                    strong: true,
                    valueKey: 'order-balance',
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const AppSectionHeader(title: 'Avances et paiements'),
            PaymentsCard(payments: paymentsOfOrder(snapshot, order.id)),
            const SizedBox(height: AppSpacing.lg),
            const AppSectionHeader(title: 'Historique'),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: events.isEmpty
                  ? const ListTile(
                      title: Text(
                        'Historique disponible après synchronisation.',
                      ),
                    )
                  : Column(
                      children: [
                        for (final event in events)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.history),
                            title: Text(orderEventLabel(event)),
                            subtitle: Text(AppFormat.dateTime(event.at)),
                            trailing: PendingBadge(state: event.syncState),
                          ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _setStatus(
    BuildContext context,
    WidgetRef ref,
    Order order,
    String status,
  ) => submitOperation(
    context,
    ref,
    BusinessOperations.setOrderStatus(order.id, status),
    successMessage: 'Statut mis à jour.',
  );

  Future<void> _pay(
    BuildContext context,
    WidgetRef ref,
    Order order,
    DateTime today,
  ) async {
    final input = await showPaymentDialog(
      context,
      title: 'Encaisser une avance',
      maxAmount: order.balanceDue,
      today: today,
    );
    if (input == null || !context.mounted) return;
    await submitOperation(
      context,
      ref,
      BusinessOperations.recordPayment(
        documentType: 'order',
        documentId: order.id,
        amount: input.amount,
        method: input.method,
        paidAt: input.paidAt,
        reference: input.reference,
        notes: input.notes,
      ),
      successMessage: 'Paiement enregistré.',
    );
  }

  Future<void> _deliver(
    BuildContext context,
    WidgetRef ref,
    ShopSnapshot snapshot,
    Order order,
    DateTime today,
  ) async {
    final missing = missingStock(snapshot, order);
    if (missing.isNotEmpty && !snapshot.settings.allowNegativeStock) {
      await showDialog<void>(
        context: context,
        builder: (context) => AppDialog(
          title: 'Stock insuffisant',
          content: Text(
            'La livraison n’est pas possible :\n${missing.join('\n')}\n\n'
            'Enregistrez d’abord une entrée de marchandises.',
          ),
          actions: [
            AppButton(
              label: 'Compris',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      );
      return;
    }
    final result = await showDialog<_DeliveryInput>(
      context: context,
      builder: (context) => _DeliveryDialog(order: order),
    );
    if (result == null || !context.mounted) return;
    await submitOperation(
      context,
      ref,
      BusinessOperations.deliverOrder(
        orderId: order.id,
        payments: [
          if (result.amount > 0)
            PaymentLine(amount: result.amount, method: result.method),
        ],
      ),
      successMessage:
          'Livraison enregistrée : la vente et la sortie de stock sont créées.',
    );
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref, Order order) async {
    final result = await showDialog<_CancelInput>(
      context: context,
      builder: (context) => _CancelOrderDialog(order: order),
    );
    if (result == null || !context.mounted) return;
    await submitOperation(
      context,
      ref,
      BusinessOperations.cancelOrder(
        orderId: order.id,
        reason: result.reason,
        refundAmount: result.refund,
        refundMethod: result.method,
      ),
      successMessage: 'Annulation enregistrée.',
    );
  }
}

String orderEventLabel(OrderEvent event) => switch (event.action) {
  'order.created' => 'Commande créée',
  'order.updated' => 'Commande modifiée',
  'order.status' => switch (event.status) {
    'confirmed' => 'Commande confirmée',
    'ready' => 'Commande prête',
    'pending' => 'Remise en attente',
    _ => 'Statut modifié',
  },
  'order.delivered' => 'Commande livrée',
  'order.cancelled' =>
    (event.refundAmount ?? 0) > 0
        ? 'Commande annulée · ${AppFormat.money(event.refundAmount!)} remboursés'
        : 'Commande annulée',
  _ => event.action,
};

class _DeliveryInput {
  const _DeliveryInput(this.amount, this.method);

  final num amount;
  final PaymentMethod method;
}

class _DeliveryDialog extends StatefulWidget {
  const _DeliveryDialog({required this.order});

  final Order order;

  @override
  State<_DeliveryDialog> createState() => _DeliveryDialogState();
}

class _DeliveryDialogState extends State<_DeliveryDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: '${widget.order.balanceDue.round()}',
  );
  PaymentMethod _method = PaymentMethod.cash;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    return AppDialog(
      title: 'Livrer la commande',
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            const Text(
              'La livraison crée la vente et sort les articles du stock. '
              'Elle ne peut être faite qu’une seule fois.',
            ),
            Text('Reste à payer : ${AppFormat.money(order.balanceDue)}'),
            if (order.balanceDue > 0) ...[
              TextFormField(
                key: const ValueKey('delivery-amount'),
                controller: _amount,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Montant encaissé à la livraison',
                  suffixText: 'FCFA',
                  helperText: '0 si le client paiera plus tard.',
                ),
                validator: (value) {
                  final base = AppTextField.validateNumber(
                    value,
                    isRequired: false,
                    allowZero: true,
                  );
                  if (base != null) return base;
                  final amount = AppFormat.parseNumber(value ?? '') ?? 0;
                  return amount > order.balanceDue
                      ? 'Le montant dépasse le reste à payer.'
                      : null;
                },
              ),
              AppDropdown<PaymentMethod>(
                label: 'Mode de paiement',
                value: _method,
                items: [
                  for (final method in PaymentMethod.values)
                    AppDropdownItem(method, paymentMethodLabel(method)),
                ],
                onChanged: (value) =>
                    setState(() => _method = value ?? PaymentMethod.cash),
              ),
            ],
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
          key: const ValueKey('delivery-confirm'),
          label: 'Confirmer la livraison',
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;
            Navigator.of(context).pop(
              _DeliveryInput(AppFormat.parseNumber(_amount.text) ?? 0, _method),
            );
          },
        ),
      ],
    );
  }
}

class _CancelInput {
  const _CancelInput(this.reason, this.refund, this.method);

  final String? reason;
  final num refund;
  final PaymentMethod method;
}

class _CancelOrderDialog extends StatefulWidget {
  const _CancelOrderDialog({required this.order});

  final Order order;

  @override
  State<_CancelOrderDialog> createState() => _CancelOrderDialogState();
}

class _CancelOrderDialogState extends State<_CancelOrderDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();
  late final _refund = TextEditingController(
    text: '${widget.order.paidAmount.round()}',
  );
  PaymentMethod _method = PaymentMethod.cash;

  @override
  void dispose() {
    _reason.dispose();
    _refund.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paid = widget.order.paidAmount;
    final refund = AppFormat.parseNumber(_refund.text) ?? 0;
    return AppDialog(
      title: 'Annuler la commande ?',
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            const Text(
              'La commande est conservée avec le statut « Annulée ». Elle '
              'n’est pas comptée comme une vente et le stock n’est pas modifié.',
            ),
            if (paid > 0) ...[
              Text('Avances reçues : ${AppFormat.money(paid)}'),
              TextFormField(
                key: const ValueKey('refund-amount'),
                controller: _refund,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Montant rendu au client',
                  suffixText: 'FCFA',
                  helperText: '0 si l’avance est conservée.',
                ),
                validator: (value) {
                  final base = AppTextField.validateNumber(
                    value,
                    isRequired: true,
                    allowZero: true,
                  );
                  if (base != null) return base;
                  return AppFormat.parseNumber(value!)! > paid
                      ? 'Le montant dépasse les avances reçues.'
                      : null;
                },
              ),
              if (refund > 0)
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
              if (refund < paid)
                Text(
                  'Conservé : ${AppFormat.money(paid - refund)} (reste dans les encaissements, hors chiffre d’affaires).',
                  style: const TextStyle(color: AppColors.textMuted),
                ),
            ],
            AppTextField(label: 'Motif', controller: _reason),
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
          key: const ValueKey('order-cancel-confirm'),
          label: 'Annuler la commande',
          variant: AppButtonVariant.danger,
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;
            Navigator.of(context).pop(
              _CancelInput(
                _reason.text.trim().isEmpty ? null : _reason.text.trim(),
                paid > 0 ? refund : 0,
                _method,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _Info extends StatelessWidget {
  const _Info(this.label, this.value, {this.strong = false, this.valueKey});

  final String label;
  final String value;
  final bool strong;
  final String? valueKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: strong
                  ? const TextStyle(fontWeight: FontWeight.w700)
                  : const TextStyle(color: AppColors.textMuted),
            ),
          ),
          Text(
            value,
            key: valueKey == null ? null : ValueKey<String>(valueKey!),
            style: TextStyle(
              fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
