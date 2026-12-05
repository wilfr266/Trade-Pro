import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/payment_dialog.dart';
import 'cart_editor.dart';

/// Vente rapide : articles, montant encaissé, client si reste à payer.
/// Le bénéfice est calculé par le serveur (coût moyen du moment).
class SaleFormPage extends ConsumerStatefulWidget {
  const SaleFormPage({super.key});

  @override
  ConsumerState<SaleFormPage> createState() => _SaleFormPageState();
}

class _SaleFormPageState extends ConsumerState<SaleFormPage> {
  final _received = TextEditingController();
  var _lines = <CartLine>[];
  String? _customerId;
  PaymentMethod _method = PaymentMethod.cash;
  bool _receivedEdited = false;
  bool _saving = false;

  @override
  void dispose() {
    _received.dispose();
    super.dispose();
  }

  num get _total => cartTotal(_lines);

  num get _receivedAmount =>
      _receivedEdited ? (AppFormat.parseNumber(_received.text) ?? 0) : _total;

  Future<void> _save() async {
    if (_lines.isEmpty) {
      AppSnackbar.error(context, 'Ajoutez au moins un article.');
      return;
    }
    final received = _receivedAmount;
    if (received > _total) {
      AppSnackbar.error(context, 'Le montant encaissé dépasse le total.');
      return;
    }
    if (received < _total && _customerId == null) {
      AppSnackbar.error(
        context,
        'Choisissez le client : il reste ${AppFormat.money(_total - received)} à payer.',
      );
      return;
    }
    setState(() => _saving = true);
    await submitOperation(
      context,
      ref,
      BusinessOperations.sale(
        items: [
          for (final line in _lines)
            ItemLine(
              variantId: line.variantId,
              quantity: line.quantity,
              unitPrice: line.unitPrice,
            ),
        ],
        payments: [
          if (received > 0) PaymentLine(amount: received, method: _method),
        ],
        customerId: _customerId,
      ),
      successMessage: 'Vente enregistrée.',
      thenGo: '/',
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final remaining = _total - _receivedAmount;
        return PageLayout(
          title: 'Nouvelle vente',
          backTo: '/',
          maxWidth: AppSpacing.formMaxWidth,
          children: [
            CartEditor(
              snapshot: snapshot,
              lines: _lines,
              onChanged: (lines) => setState(() => _lines = lines),
            ),
            const SizedBox(height: AppSpacing.lg),
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacing.md,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Total',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      Text(
                        AppFormat.money(_total),
                        key: const ValueKey('sale-total'),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  AppTextField.amount(
                    key: const ValueKey('sale-received'),
                    label: 'Montant encaissé',
                    controller: _received,
                    helper: _receivedEdited
                        ? null
                        : 'Par défaut : le total (${AppFormat.money(_total)}).',
                    onChanged: (_) => setState(() => _receivedEdited = true),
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
                  AppDropdown<String?>(
                    label: 'Client',
                    value: _customerId,
                    items: [
                      const AppDropdownItem(null, 'Client de passage'),
                      for (final customer in snapshot.customers.values)
                        if (customer.isActive)
                          AppDropdownItem(customer.id, customer.name),
                    ],
                    onChanged: (value) => setState(() => _customerId = value),
                  ),
                  if (remaining > 0)
                    Text(
                      'Reste à payer : ${AppFormat.money(remaining)} (client obligatoire)',
                      style: const TextStyle(
                        color: AppColors.warning,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  AppButton(
                    key: const ValueKey('save-sale'),
                    label: 'Valider la vente',
                    icon: Icons.check,
                    isLoading: _saving,
                    onPressed: _lines.isEmpty ? null : _save,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
