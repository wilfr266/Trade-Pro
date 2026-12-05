import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../stock/presentation/product_picker.dart';

/// Entrée de marchandises : quantités par variante, coût unitaire, paiement.
class StockEntryPage extends ConsumerStatefulWidget {
  const StockEntryPage({this.initialProductId, super.key});

  final String? initialProductId;

  @override
  ConsumerState<StockEntryPage> createState() => _StockEntryPageState();
}

class _StockEntryPageState extends ConsumerState<StockEntryPage> {
  final _formKey = GlobalKey<FormState>();
  final _cost = TextEditingController();
  final Map<String, TextEditingController> _quantities = {};
  String? _supplierId;
  String? _productId;
  bool _paid = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _productId = widget.initialProductId;
  }

  @override
  void dispose() {
    _cost.dispose();
    for (final controller in _quantities.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _quantityFor(String variantId) =>
      _quantities.putIfAbsent(variantId, TextEditingController.new);

  /// Produit dont le coût d'achat a déjà été proposé dans le champ.
  String? _prefilledFor;

  void _prefillCost(ShopSnapshot snapshot) {
    final productId = _productId;
    if (productId == null || _prefilledFor == productId) return;
    final product = snapshot.products[productId];
    if (product == null) return;
    _prefilledFor = productId;
    _cost.text = product.purchasePrice > 0
        ? '${product.purchasePrice.round()}'
        : '';
  }

  void _selectProduct(ShopSnapshot snapshot, String productId) {
    setState(() {
      _productId = productId;
      _prefillCost(snapshot);
    });
  }

  Map<String, num> _enteredQuantities(ShopSnapshot snapshot) => {
    for (final variant in snapshot.variantsOf(_productId ?? ''))
      if (AppFormat.parseNumber(_quantityFor(variant.id).text) case final q?
          when q > 0)
        variant.id: q,
  };

  Future<void> _save(ShopSnapshot snapshot) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final quantities = _enteredQuantities(snapshot);
    if (quantities.isEmpty) {
      AppSnackbar.error(context, 'Saisissez au moins une quantité.');
      return;
    }
    final cost = AppFormat.parseNumber(_cost.text) ?? 0;
    final total = quantities.values.fold<num>(0, (sum, q) => sum + q * cost);
    setState(() => _saving = true);
    await submitOperation(
      context,
      ref,
      BusinessOperations.stockEntry(
        items: [
          for (final entry in quantities.entries)
            ItemLine(
              variantId: entry.key,
              quantity: entry.value,
              unitCost: cost,
            ),
        ],
        paidAmount: _paid ? total : 0,
        supplierId: _supplierId,
        supplierName: _supplierId == null
            ? null
            : snapshot.suppliers[_supplierId]?.name,
      ),
      successMessage: 'Entrée enregistrée.',
      thenGo: '/stock/$_productId',
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        _prefillCost(snapshot);
        final variants = [
          for (final variant in snapshot.variantsOf(_productId ?? ''))
            if (variant.isActive) variant,
        ];
        final cost = AppFormat.parseNumber(_cost.text) ?? 0;
        final total = _enteredQuantities(
          snapshot,
        ).values.fold<num>(0, (sum, q) => sum + q * cost);
        return PageLayout(
          title: 'Entrée de marchandises',
          backTo: '/mouvements',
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
                    ProductPickerField(
                      snapshot: snapshot,
                      productId: _productId,
                      onChanged: (id) => _selectProduct(snapshot, id),
                    ),
                    for (final variant in variants)
                      AppTextField.quantity(
                        key: ValueKey('qty-${variant.id}'),
                        label: variant.isDefault
                            ? 'Quantité reçue'
                            : 'Quantité reçue · ${variant.label}',
                        controller: _quantityFor(variant.id),
                        isRequired: false,
                        helper:
                            'En stock : ${AppFormat.quantity(snapshot.quantityOfVariant(variant.id))}',
                        onChanged: (_) => setState(() {}),
                      ),
                    if (_productId != null) ...[
                      AppTextField.amount(
                        key: const ValueKey('field-cost'),
                        label: 'Coût d’achat unitaire',
                        controller: _cost,
                        isRequired: true,
                        onChanged: (_) => setState(() {}),
                      ),
                      DropdownButtonFormField<String>(
                        key: const ValueKey('entry-supplier'),
                        initialValue: _supplierId,
                        decoration: const InputDecoration(
                          labelText: 'Fournisseur',
                        ),
                        items: [
                          for (final supplier
                              in snapshot.suppliers.values
                                  .where((item) => item.isActive)
                                  .toList()
                                ..sort((a, b) => a.name.compareTo(b.name)))
                            DropdownMenuItem(
                              value: supplier.id,
                              child: Text(supplier.name),
                            ),
                        ],
                        onChanged: (value) =>
                            setState(() => _supplierId = value),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Marchandise payée'),
                        subtitle: const Text(
                          'Le montant est compté dans la trésorerie.',
                        ),
                        value: _paid,
                        onChanged: (value) => setState(() => _paid = value),
                      ),
                      Text(
                        'Total de l’entrée : ${AppFormat.money(total)}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const Text(
                        'Le coût moyen pondéré du stock sera recalculé.',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                      AppButton(
                        key: const ValueKey('save-entry'),
                        label: 'Enregistrer l’entrée',
                        icon: Icons.check,
                        isLoading: _saving,
                        onPressed: () => _save(snapshot),
                      ),
                    ],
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
