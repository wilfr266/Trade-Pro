import 'package:flutter/material.dart';

import '../../core/theme/app_spacing.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_dialog.dart';
import '../../core/widgets/app_inputs.dart';
import '../../core/widgets/app_text_field.dart';
import '../sync/business_operations.dart';

String paymentMethodLabel(PaymentMethod method) => switch (method) {
  PaymentMethod.cash => 'Espèces',
  PaymentMethod.wave => 'Wave',
  PaymentMethod.orangeMoney => 'Orange Money',
  PaymentMethod.mtnMoney => 'MTN Money',
  PaymentMethod.moovMoney => 'Moov Money',
  PaymentMethod.bank => 'Banque',
  PaymentMethod.other => 'Autre',
};

String paymentMethodCodeLabel(String code) =>
    PaymentMethod.values
        .where((m) => m.code == code)
        .map(paymentMethodLabel)
        .firstOrNull ??
    code;

class PaymentInput {
  const PaymentInput({
    required this.amount,
    required this.method,
    required this.paidAt,
    this.reference,
    this.notes,
  });

  final num amount;
  final PaymentMethod method;

  /// Date réelle de l'encaissement (jamais celle de la vente).
  final DateTime paidAt;
  final String? reference;
  final String? notes;
}

/// Saisie d'un encaissement plafonné au reste à payer.
Future<PaymentInput?> showPaymentDialog(
  BuildContext context, {
  required String title,
  required num maxAmount,
  required DateTime today,
  num? defaultAmount,
}) => showDialog<PaymentInput>(
  context: context,
  builder: (context) => _PaymentDialog(
    title: title,
    maxAmount: maxAmount,
    today: today,
    defaultAmount: defaultAmount ?? maxAmount,
  ),
);

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({
    required this.title,
    required this.maxAmount,
    required this.today,
    required this.defaultAmount,
  });

  final String title;
  final num maxAmount;
  final DateTime today;
  final num defaultAmount;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: '${widget.defaultAmount.round()}',
  );
  final _reference = TextEditingController();
  final _notes = TextEditingController();
  PaymentMethod _method = PaymentMethod.cash;
  late DateTime _date = widget.today;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final now = DateTime.now();
    final sameDay =
        _date.year == widget.today.year &&
        _date.month == widget.today.month &&
        _date.day == widget.today.day;
    Navigator.of(context).pop(
      PaymentInput(
        amount: AppFormat.parseNumber(_amount.text)!,
        method: _method,
        // Aujourd'hui : l'heure réelle ; autre jour : midi de ce jour-là.
        paidAt: sameDay
            ? now
            : DateTime(_date.year, _date.month, _date.day, 12),
        reference: _reference.text.trim().isEmpty
            ? null
            : _reference.text.trim(),
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: widget.title,
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            Text('Reste à payer : ${AppFormat.money(widget.maxAmount)}'),
            TextFormField(
              key: const ValueKey('payment-amount'),
              controller: _amount,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Montant reçu *',
                suffixText: 'FCFA',
              ),
              validator: (value) {
                final base = AppTextField.validateNumber(
                  value,
                  isRequired: true,
                  allowZero: false,
                );
                if (base != null) return base;
                if (AppFormat.parseNumber(value!)! > widget.maxAmount) {
                  return 'Le montant dépasse le reste à payer.';
                }
                return null;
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
            AppDatePicker(
              label: 'Date du paiement',
              value: _date,
              lastDate: widget.today,
              onChanged: (value) => setState(() => _date = value),
            ),
            AppTextField(label: 'Référence', controller: _reference),
            AppTextField(label: 'Commentaire', controller: _notes),
          ],
        ),
      ),
      actions: [
        AppButton(
          label: 'Annuler',
          variant: AppButtonVariant.text,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppButton(
          key: const ValueKey('payment-submit'),
          label: 'Enregistrer',
          onPressed: _submit,
        ),
      ],
    );
  }
}
