import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../stock/application/stock_catalog.dart';
import '../../stock/presentation/product_picker.dart';

/// Ligne d'une vente ou d'une commande en cours de saisie.
class CartLine {
  const CartLine(this.variantId, this.quantity, this.unitPrice);

  final String variantId;
  final num quantity;
  final num unitPrice;

  num get total => quantity * unitPrice;
}

num cartTotal(List<CartLine> lines, {num discount = 0}) =>
    (lines.fold<num>(0, (sum, line) => sum + line.total) - discount).round();

/// Ajout d'articles (produit, variante, quantité, prix) et liste des lignes.
/// [requireStock] : une vente vérifie le stock projeté ; une commande non
/// (le stock n'est sorti qu'à la livraison).
class CartEditor extends StatefulWidget {
  const CartEditor({
    required this.snapshot,
    required this.lines,
    required this.onChanged,
    this.requireStock = true,
    super.key,
  });

  final ShopSnapshot snapshot;
  final List<CartLine> lines;
  final ValueChanged<List<CartLine>> onChanged;
  final bool requireStock;

  @override
  State<CartEditor> createState() => _CartEditorState();
}

class _CartEditorState extends State<CartEditor> {
  final _formKey = GlobalKey<FormState>();
  final _quantity = TextEditingController(text: '1');
  final _price = TextEditingController();
  String? _productId;
  String? _variantId;

  @override
  void dispose() {
    _quantity.dispose();
    _price.dispose();
    super.dispose();
  }

  ShopSnapshot get _snapshot => widget.snapshot;

  String? get _selectedVariant {
    final sizes = _snapshot
        .variantsOf(_productId ?? '')
        .where((v) => v.isActive);
    return sizes.length == 1 ? sizes.single.id : _variantId;
  }

  void _pick(String productId) => setState(() {
    _productId = productId;
    _variantId = null;
    _price.text =
        '${(_snapshot.products[productId]?.sellingPrice ?? 0).round()}';
  });

  void _pickVariant(String? variantId) => setState(() {
    _variantId = variantId;
    final variant = _snapshot.variants[variantId];
    if (variant != null) {
      _price.text = '${_snapshot.sellingPriceOf(variant).round()}';
    }
  });

  void _add() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final variantId = _selectedVariant;
    if (variantId == null) {
      AppSnackbar.error(context, 'Choisissez une variante.');
      return;
    }
    final quantity = AppFormat.parseNumber(_quantity.text)!;
    if (widget.requireStock && !_snapshot.settings.allowNegativeStock) {
      final inCart = widget.lines
          .where((line) => line.variantId == variantId)
          .fold<num>(0, (sum, line) => sum + line.quantity);
      final available = _snapshot.quantityOfVariant(variantId);
      if (inCart + quantity > available) {
        AppSnackbar.error(
          context,
          'Stock insuffisant : '
          '${quantityWithUnit(available, _snapshot.unitOf(_productId!), AppFormat.quantity)} '
          'disponible(s).',
        );
        return;
      }
    }
    widget.onChanged([
      ...widget.lines,
      CartLine(variantId, quantity, AppFormat.parseNumber(_price.text) ?? 0),
    ]);
    setState(() {
      _productId = null;
      _variantId = null;
      _quantity.text = '1';
      _price.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sizes = [
      for (final v in _snapshot.variantsOf(_productId ?? ''))
        if (v.isActive) v,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Form(
          key: _formKey,
          child: AppCard(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacing.md,
              children: [
                Text('Ajouter un article', style: theme.textTheme.titleMedium),
                ProductPickerField(
                  key: ValueKey('picker-${widget.lines.length}'),
                  snapshot: _snapshot,
                  productId: _productId,
                  onChanged: _pick,
                  blockOutOfStock:
                      widget.requireStock &&
                      !_snapshot.settings.allowNegativeStock,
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
                          '${size.label} (${AppFormat.quantity(_snapshot.quantityOfVariant(size.id))} en stock)',
                        ),
                    ],
                    onChanged: _pickVariant,
                  ),
                if (_productId != null) ...[
                  AppResponsiveGrid(
                    minItemWidth: 200,
                    children: [
                      AppTextField.quantity(
                        key: const ValueKey('cart-quantity'),
                        label: _snapshot.unitOf(_productId!) == null
                            ? 'Quantité'
                            : 'Quantité (${_snapshot.unitOf(_productId!)!.abbreviation})',
                        controller: _quantity,
                      ),
                      AppTextField.amount(
                        key: const ValueKey('cart-price'),
                        label: 'Prix unitaire',
                        controller: _price,
                        isRequired: true,
                      ),
                    ],
                  ),
                  AppButton(
                    key: const ValueKey('cart-add'),
                    label: 'Ajouter',
                    icon: Icons.add_shopping_cart,
                    variant: AppButtonVariant.secondary,
                    onPressed: _add,
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text('Articles', style: theme.textTheme.titleMedium),
        const SizedBox(height: AppSpacing.sm),
        if (widget.lines.isEmpty)
          const Text(
            'Aucun article pour l’instant.',
            style: TextStyle(color: AppColors.textMuted),
          ),
        for (final (index, line) in widget.lines.indexed)
          CartLineTile(
            snapshot: _snapshot,
            line: line,
            onRemove: () =>
                widget.onChanged([...widget.lines]..removeAt(index)),
          ),
      ],
    );
  }
}

class CartLineTile extends StatelessWidget {
  const CartLineTile({
    required this.snapshot,
    required this.line,
    this.onRemove,
    super.key,
  });

  final ShopSnapshot snapshot;
  final CartLine line;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final variant = snapshot.variants[line.variantId];
    final product = snapshot.products[variant?.productId]?.name ?? 'Produit';
    final size = variant == null || variant.isDefault
        ? ''
        : ' · ${variant.label}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$product$size\n${AppFormat.quantity(line.quantity)} × ${AppFormat.money(line.unitPrice)}',
            ),
          ),
          Text(AppFormat.money(line.total)),
          if (onRemove != null)
            IconButton(
              tooltip: 'Retirer',
              icon: const Icon(Icons.delete_outline),
              onPressed: onRemove,
            ),
        ],
      ),
    );
  }
}
