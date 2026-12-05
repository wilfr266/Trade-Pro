import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/providers/clock_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/payment_dialog.dart';

class ExpenseFormPage extends ConsumerStatefulWidget {
  const ExpenseFormPage({super.key});

  @override
  ConsumerState<ExpenseFormPage> createState() => _ExpenseFormPageState();
}

class _ExpenseFormPageState extends ConsumerState<ExpenseFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _label = TextEditingController();
  final _amount = TextEditingController();
  String? _categoryId;
  DateTime? _date;
  PaymentMethod _method = PaymentMethod.cash;
  bool _saving = false;

  @override
  void dispose() {
    _label.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save(DateTime today) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    await submitOperation(
      context,
      ref,
      BusinessOperations.expense(
        label: _label.text.trim(),
        amount: AppFormat.parseNumber(_amount.text)!,
        categoryId: _categoryId,
        date: _date ?? today,
        method: _method,
      ),
      successMessage: 'Dépense enregistrée.',
      thenGo: '/depenses',
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(clockProvider)();
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) => PageLayout(
        title: 'Nouvelle dépense',
        backTo: '/depenses',
        maxWidth: AppSpacing.formMaxWidth,
        children: [
          Form(
            key: _formKey,
            child: AppCard(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacing.md,
                children: [
                  AppTextField(
                    key: const ValueKey('expense-label'),
                    label: 'Libellé',
                    controller: _label,
                    isRequired: true,
                    hint: 'Ex. : taxi pour livraison',
                  ),
                  AppTextField.amount(
                    key: const ValueKey('expense-amount'),
                    label: 'Montant',
                    controller: _amount,
                    isRequired: true,
                    allowZero: false,
                  ),
                  AppDropdown<String?>(
                    label: 'Catégorie',
                    value: _categoryId,
                    items: [
                      const AppDropdownItem(null, 'Autres'),
                      for (final category in snapshot.expenseCategories.values)
                        if (category.name.toLowerCase() != 'autres')
                          AppDropdownItem(category.id, category.name),
                    ],
                    onChanged: (value) => setState(() => _categoryId = value),
                  ),
                  AppDatePicker(
                    label: 'Date',
                    value: _date ?? today,
                    lastDate: today,
                    onChanged: (value) => setState(() => _date = value),
                  ),
                  AppDropdown<PaymentMethod>(
                    label: 'Moyen de paiement',
                    value: _method,
                    items: [
                      for (final method in PaymentMethod.values)
                        AppDropdownItem(method, paymentMethodLabel(method)),
                    ],
                    onChanged: (value) =>
                        setState(() => _method = value ?? PaymentMethod.cash),
                  ),
                  AppButton(
                    key: const ValueKey('save-expense'),
                    label: 'Enregistrer la dépense',
                    icon: Icons.check,
                    isLoading: _saving,
                    onPressed: () => _save(today),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
