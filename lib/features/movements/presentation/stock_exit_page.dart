import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../stock/presentation/product_picker.dart';
import '../application/movement_types.dart';

const _exitTypes = [
  ManualMovement.loss,
  ManualMovement.damage,
  ManualMovement.internalUse,
  ManualMovement.supplierReturn,
  ManualMovement.negativeAdjustment,
];

/// Sortie hors vente (perte, casse, usage interne, retour fournisseur).
class StockExitPage extends ConsumerStatefulWidget {
  const StockExitPage({this.initialProductId, super.key});

  final String? initialProductId;

  @override
  ConsumerState<StockExitPage> createState() => _StockExitPageState();
}

class _StockExitPageState extends ConsumerState<StockExitPage> {
  final _formKey = GlobalKey<FormState>();
  final _quantity = TextEditingController();
  final _reason = TextEditingController();
  String? _productId;
  String? _variantId;
  ManualMovement _type = ManualMovement.loss;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _productId = widget.initialProductId;
  }

  @override
  void dispose() {
    _quantity.dispose();
    _reason.dispose();
    super.dispose();
  }

  String? _selectedVariant(ShopSnapshot snapshot) {
    final sizes = snapshot
        .variantsOf(_productId ?? '')
        .where((v) => v.isActive);
    if (sizes.length == 1) return sizes.single.id;
    return _variantId;
  }

  Future<void> _save(ShopSnapshot snapshot) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final variantId = _selectedVariant(snapshot);
    if (variantId == null) return;
    final quantity = AppFormat.parseNumber(_quantity.text)!;
    final available = snapshot.quantityOfVariant(variantId);
    if (quantity > available && !snapshot.settings.allowNegativeStock) {
      AppSnackbar.error(
        context,
        'Stock insuffisant : ${AppFormat.quantity(available)} disponible(s).',
      );
      return;
    }
    final product = snapshot.products[_productId]?.name ?? '';
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Confirmer la sortie',
      message:
          '${movementTypeInfo(_type.code).label} de '
          '${AppFormat.quantity(quantity)} × $product. Le stock passera de '
          '${AppFormat.quantity(available)} à '
          '${AppFormat.quantity(available - quantity)}.',
      confirmLabel: 'Enregistrer la sortie',
    );
    if (!confirmed || !mounted) return;
    setState(() => _saving = true);
    await submitOperation(
      context,
      ref,
      BusinessOperations.stockMovement(
        variantId: variantId,
        type: _type,
        quantity: quantity,
        reason: _reason.text.trim().isEmpty ? null : _reason.text.trim(),
      ),
      successMessage: 'Sortie enregistrée.',
      thenGo: '/stock/$_productId',
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final sizes = [
          for (final v in snapshot.variantsOf(_productId ?? ''))
            if (v.isActive) v,
        ];
        final variantId = _selectedVariant(snapshot);
        return PageLayout(
          title: 'Sortie de stock',
          subtitle: 'Pour une vente, utilisez « Vente ».',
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
                      onChanged: (id) => setState(() {
                        _productId = id;
                        _variantId = null;
                      }),
                    ),
                    if (sizes.length > 1)
                      AppDropdown<String>(
                        key: ValueKey('size-$_productId'),
                        label: 'Variante',
                        isRequired: true,
                        value: _variantId,
                        items: [
                          for (final size in sizes)
                            AppDropdownItem(
                              size.id,
                              '${size.label} (${AppFormat.quantity(snapshot.quantityOfVariant(size.id))} en stock)',
                            ),
                        ],
                        onChanged: (value) =>
                            setState(() => _variantId = value),
                      ),
                    AppDropdown<ManualMovement>(
                      label: 'Type de sortie',
                      isRequired: true,
                      value: _type,
                      items: [
                        for (final type in _exitTypes)
                          AppDropdownItem(
                            type,
                            movementTypeInfo(type.code).label,
                          ),
                      ],
                      onChanged: (value) =>
                          setState(() => _type = value ?? ManualMovement.loss),
                    ),
                    AppTextField.quantity(
                      key: const ValueKey('field-quantity'),
                      label: 'Quantité',
                      controller: _quantity,
                      helper: variantId == null
                          ? null
                          : 'En stock : ${AppFormat.quantity(snapshot.quantityOfVariant(variantId))}',
                    ),
                    AppTextField(
                      label: 'Motif',
                      controller: _reason,
                      hint: 'Ex. : article abîmé pendant le transport',
                    ),
                    AppButton(
                      key: const ValueKey('save-exit'),
                      label: 'Enregistrer la sortie',
                      icon: Icons.check,
                      isLoading: _saving,
                      onPressed: () => _save(snapshot),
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
