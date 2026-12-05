import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/providers/clock_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/payment_dialog.dart';
import '../../customers/presentation/quick_customer_dialog.dart';
import '../../sales/presentation/cart_editor.dart';

/// Création d'une commande. Elle ne touche pas au stock : la sortie a lieu à
/// la livraison (règle du Tome 2). La référence est attribuée par le serveur.
class OrderFormPage extends ConsumerStatefulWidget {
  const OrderFormPage({this.initialCustomerId, super.key});

  final String? initialCustomerId;

  @override
  ConsumerState<OrderFormPage> createState() => _OrderFormPageState();
}

class _OrderFormPageState extends ConsumerState<OrderFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _discount = TextEditingController();
  final _advance = TextEditingController();
  final _notes = TextEditingController();
  var _lines = <CartLine>[];
  String? _customerId;
  CustomerDraft? _newCustomer;
  DateTime? _dueDate;
  PaymentMethod _method = PaymentMethod.cash;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _customerId = widget.initialCustomerId;
  }

  @override
  void dispose() {
    _discount.dispose();
    _advance.dispose();
    _notes.dispose();
    super.dispose();
  }

  num get _discountAmount => AppFormat.parseNumber(_discount.text) ?? 0;
  num get _subtotal => cartTotal(_lines);
  num get _total => cartTotal(_lines, discount: _discountAmount);
  num get _advanceAmount => AppFormat.parseNumber(_advance.text) ?? 0;

  String _customerLabel(ShopSnapshot snapshot) =>
      _newCustomer?.name ?? snapshot.customers[_customerId]?.name ?? '';

  Future<void> _addCustomer(ShopSnapshot snapshot) async {
    final result = await showQuickCustomerDialog(context, snapshot);
    if (!mounted || result == null) return;
    setState(() {
      if (result is String) {
        _customerId = result;
        _newCustomer = null;
      } else if (result is CustomerDraft) {
        _newCustomer = result;
        _customerId = null;
      }
    });
  }

  Future<void> _review(ShopSnapshot snapshot) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_customerId == null && _newCustomer == null) {
      AppSnackbar.error(context, 'Choisissez ou ajoutez le client.');
      return;
    }
    if (_lines.isEmpty) {
      AppSnackbar.error(context, 'Ajoutez au moins un article.');
      return;
    }
    if (_discountAmount > _subtotal) {
      AppSnackbar.error(context, 'La remise dépasse le montant des articles.');
      return;
    }
    if (_advanceAmount > _total) {
      AppSnackbar.error(context, 'L’avance dépasse le total de la commande.');
      return;
    }
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Récapitulatif de la commande',
      message:
          'Le stock ne sera diminué qu’à la livraison. La référence sera '
          'attribuée à l’enregistrement sur le serveur.',
      confirmLabel: 'Enregistrer la commande',
      details: Column(
        key: const ValueKey('order-recap'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Client : ${_customerLabel(snapshot)}'),
          for (final line in _lines)
            CartLineTile(snapshot: snapshot, line: line),
          if (_discountAmount > 0)
            Text('Remise : ${AppFormat.money(_discountAmount)}'),
          Text(
            'Total : ${AppFormat.money(_total)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          Text('Avance : ${AppFormat.money(_advanceAmount)}'),
          Text('Reste à payer : ${AppFormat.money(_total - _advanceAmount)}'),
          Text(
            _dueDate == null
                ? 'Livraison : date non fixée'
                : 'Livraison prévue : ${AppFormat.date(_dueDate!)}',
          ),
        ],
      ),
    );
    if (!confirmed || !mounted) return;
    await _save();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final gateway = ref.read(operationGatewayProvider);
    try {
      var customerId = _customerId;
      if (_newCustomer != null) {
        // La file est traitée dans l'ordre : le client existe avant la commande.
        final customer = BusinessOperations.upsertCustomer(
          name: _newCustomer!.name,
          phone: _newCustomer!.phone,
        );
        await gateway.submit(customer);
        customerId = customer.entityId;
      }
      final order = BusinessOperations.createOrder(
        customerId: customerId!,
        items: [
          for (final line in _lines)
            ItemLine(
              variantId: line.variantId,
              quantity: line.quantity,
              unitPrice: line.unitPrice,
            ),
        ],
        dueDate: _dueDate,
        discountAmount: _discountAmount > 0 ? _discountAmount : null,
        advance: _advanceAmount > 0
            ? PaymentLine(amount: _advanceAmount, method: _method)
            : null,
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      );
      await gateway.submit(order);
      if (!mounted) return;
      AppSnackbar.show(
        context,
        'Commande enregistrée. Envoi au serveur dès que possible.',
      );
      context.go('/commandes/${order.entityId}');
    } catch (_) {
      if (mounted) {
        AppSnackbar.error(
          context,
          'La commande n’a pas pu être enregistrée. Réessayez.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(clockProvider)();
    final theme = Theme.of(context);
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final customers =
            snapshot.customers.values.where((c) => c.isActive).toList()..sort(
              (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
            );
        return PageLayout(
          title: 'Nouvelle commande',
          subtitle: 'Les champs marqués * sont obligatoires.',
          backTo: '/commandes',
          maxWidth: AppSpacing.formMaxWidth,
          children: [
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacing.md,
                children: [
                  Text('Client', style: theme.textTheme.titleMedium),
                  if (_newCustomer != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.person_add_alt),
                      title: Text(_newCustomer!.name),
                      subtitle: Text(
                        '${_newCustomer!.phone ?? 'Sans téléphone'} · nouveau client',
                      ),
                      trailing: IconButton(
                        tooltip: 'Retirer',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _newCustomer = null),
                      ),
                    )
                  else
                    AppDropdown<String>(
                      key: const ValueKey('order-customer'),
                      label: 'Client existant',
                      isRequired: true,
                      value: _customerId,
                      items: [
                        for (final customer in customers)
                          AppDropdownItem(
                            customer.id,
                            customer.phone == null
                                ? customer.name
                                : '${customer.name} · ${customer.phone}',
                          ),
                      ],
                      onChanged: (value) => setState(() => _customerId = value),
                    ),
                  AppButton(
                    key: const ValueKey('order-new-customer'),
                    label: 'Nouveau client',
                    icon: Icons.person_add_alt,
                    variant: AppButtonVariant.text,
                    onPressed: () => _addCustomer(snapshot),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            CartEditor(
              snapshot: snapshot,
              lines: _lines,
              requireStock: false,
              onChanged: (lines) => setState(() => _lines = lines),
            ),
            const SizedBox(height: AppSpacing.lg),
            Form(
              key: _formKey,
              child: AppCard(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.md,
                  children: [
                    AppTextField.amount(
                      key: const ValueKey('order-discount'),
                      label: 'Remise',
                      controller: _discount,
                      onChanged: (_) => setState(() {}),
                    ),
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
                          key: const ValueKey('order-total'),
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    AppTextField.amount(
                      key: const ValueKey('order-advance'),
                      label: 'Avance reçue',
                      controller: _advance,
                      onChanged: (_) => setState(() {}),
                    ),
                    if (_advanceAmount > 0)
                      AppDropdown<PaymentMethod>(
                        label: 'Mode de paiement de l’avance',
                        value: _method,
                        items: [
                          for (final method in PaymentMethod.values)
                            AppDropdownItem(method, paymentMethodLabel(method)),
                        ],
                        onChanged: (value) => setState(
                          () => _method = value ?? PaymentMethod.cash,
                        ),
                      ),
                    AppDatePicker(
                      label: 'Livraison prévue',
                      value: _dueDate,
                      firstDate: today,
                      onChanged: (value) => setState(() => _dueDate = value),
                    ),
                    AppTextField(
                      label: 'Note',
                      controller: _notes,
                      maxLines: 2,
                    ),
                    if (_total - _advanceAmount > 0 && _lines.isNotEmpty)
                      Text(
                        'Reste à payer : ${AppFormat.money(_total - _advanceAmount)}',
                        style: const TextStyle(color: AppColors.textMuted),
                      ),
                    AppButton(
                      key: const ValueKey('order-review'),
                      label: 'Vérifier et enregistrer',
                      icon: Icons.fact_check_outlined,
                      isLoading: _saving,
                      onPressed: () => _review(snapshot),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
