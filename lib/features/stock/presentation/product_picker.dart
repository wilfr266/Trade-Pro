import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../application/stock_catalog.dart';
import 'product_card.dart';
import 'product_image.dart';

/// Champ de choix d'un produit : affiche le produit retenu (photo, prix,
/// stock) et ouvre le sélecteur illustré.
class ProductPickerField extends StatelessWidget {
  const ProductPickerField({
    required this.snapshot,
    required this.productId,
    required this.onChanged,
    this.label = 'Produit',
    this.blockOutOfStock = false,
    super.key,
  });

  final ShopSnapshot snapshot;
  final String? productId;
  final ValueChanged<String> onChanged;
  final String label;

  /// Vente sans stock négatif autorisé : les produits en rupture sont
  /// visibles mais ne peuvent pas être choisis.
  final bool blockOutOfStock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final product = snapshot.products[productId];
    final row = product == null ? null : productRow(snapshot, product);
    return FormField<String>(
      initialValue: productId,
      validator: (_) => productId == null ? 'Choisissez un produit.' : null,
      builder: (field) {
        final hasError = field.errorText != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppSpacing.radius),
              child: InkWell(
                key: const ValueKey('product-picker'),
                borderRadius: BorderRadius.circular(AppSpacing.radius),
                onTap: () async {
                  final picked = await showProductPicker(
                    context,
                    snapshot: snapshot,
                    selectedId: productId,
                    blockOutOfStock: blockOutOfStock,
                  );
                  if (picked != null) {
                    field.didChange(picked);
                    onChanged(picked);
                  }
                },
                child: Container(
                  constraints: const BoxConstraints(minHeight: 72),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppSpacing.radius),
                    border: Border.all(
                      color: hasError
                          ? AppColors.danger
                          : row != null
                          ? AppColors.primary
                          : AppColors.borderStrong,
                      width: row != null || hasError ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      if (row != null)
                        ProductImage(
                          path: row.product.imagePath,
                          localPath: row.product.localImagePath,
                          name: row.product.name,
                          size: 56,
                        )
                      else
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(
                              AppSpacing.radius,
                            ),
                          ),
                          child: const Icon(
                            Icons.grid_view_rounded,
                            color: AppColors.primary,
                          ),
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$label *',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: hasError
                                    ? AppColors.danger
                                    : AppColors.textMuted,
                              ),
                            ),
                            Text(
                              row?.product.name ?? 'Choisir un produit',
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: row == null ? AppColors.primary : null,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (row != null)
                              Text(
                                [
                                  if (row.product.sku != null)
                                    'Réf. ${row.product.sku}',
                                  AppFormat.money(row.product.sellingPrice),
                                  '${quantityWithUnit(row.totalQuantity, row.unit, AppFormat.quantity)} '
                                      'en stock',
                                ].join(' · '),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: AppColors.textMuted,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ),
                      Icon(
                        row == null ? Icons.chevron_right : Icons.swap_horiz,
                        color: AppColors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (hasError)
              Padding(
                padding: const EdgeInsets.only(left: 12, top: 6),
                child: Text(
                  field.errorText!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.danger,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Ouvre le sélecteur illustré : feuille plein écran sur téléphone,
/// dialogue de largeur contrôlée sur tablette. Retourne l'identifiant du
/// produit choisi, ou null si l'utilisateur revient sans choisir (les
/// autres informations du formulaire restent intactes).
Future<String?> showProductPicker(
  BuildContext context, {
  required ShopSnapshot snapshot,
  String? selectedId,
  bool blockOutOfStock = false,
}) {
  final picker = ProductPickerPanel(
    snapshot: snapshot,
    selectedId: selectedId,
    blockOutOfStock: blockOutOfStock,
  );
  final width = MediaQuery.sizeOf(context).width;
  if (width < 600) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      useSafeArea: true,
      builder: (context) =>
          FractionallySizedBox(heightFactor: 0.94, child: picker),
    );
  }
  return showDialog<String>(
    context: context,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.all(AppSpacing.lg),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 1040,
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        child: picker,
      ),
    ),
  );
}

/// Contenu du sélecteur : recherche instantanée, disponibilité, catégories,
/// tri, puis grille de photos construite à la demande.
class ProductPickerPanel extends StatefulWidget {
  const ProductPickerPanel({
    required this.snapshot,
    this.selectedId,
    this.blockOutOfStock = false,
    super.key,
  });

  final ShopSnapshot snapshot;
  final String? selectedId;
  final bool blockOutOfStock;

  @override
  State<ProductPickerPanel> createState() => _ProductPickerPanelState();
}

class _ProductPickerPanelState extends State<ProductPickerPanel> {
  String _query = '';
  String? _categoryId;
  StockAvailability _availability = StockAvailability.all;
  StockSort _sort = StockSort.name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = widget.snapshot;
    final rows = stockRows(
      snapshot,
      query: _query,
      categoryId: _categoryId,
      availability: _availability,
      sort: _sort,
    );
    final categories = [
      for (final category in snapshot.categories.values)
        (category.id, category.name),
    ]..sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));

    return Material(
      color: AppColors.background,
      child: Column(
        children: [
          Container(
            color: AppColors.surface,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.sm,
              AppSpacing.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Choisir un produit',
                            style: theme.textTheme.titleLarge,
                          ),
                          Text(
                            '${rows.length} produit(s)',
                            key: const ValueKey('picker-count'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('picker-close'),
                      tooltip: 'Revenir sans choisir',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: CatalogFilterBar(
                    categories: categories,
                    categoryId: _categoryId,
                    availability: _availability,
                    sort: _sort,
                    availabilities: const [
                      StockAvailability.all,
                      StockAvailability.inStock,
                      StockAvailability.low,
                    ],
                    onQuery: (value) => setState(() => _query = value),
                    onCategory: (value) => setState(() => _categoryId = value),
                    onAvailability: (value) =>
                        setState(() => _availability = value),
                    onSort: (value) => setState(() => _sort = value),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: rows.isEmpty
                ? const Center(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.all(AppSpacing.lg),
                      child: AppEmptyState(
                        icon: Icons.search_off,
                        title: 'Aucun produit trouvé',
                        message: 'Modifiez la recherche ou les filtres.',
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      const padding = AppSpacing.md;
                      final layout = ProductGridLayout.of(
                        context,
                        constraints.maxWidth - padding * 2,
                      );
                      return GridView.builder(
                        key: const ValueKey('picker-grid'),
                        padding: const EdgeInsets.all(padding),
                        gridDelegate: layout.delegate(),
                        itemCount: rows.length,
                        itemBuilder: (context, index) {
                          final row = rows[index];
                          final blocked =
                              widget.blockOutOfStock && row.totalQuantity <= 0;
                          return ProductGridCard(
                            key: ValueKey('pick-${row.product.id}'),
                            row: row,
                            categoryName: snapshot
                                .categories[row.product.categoryId]
                                ?.name,
                            selected: row.product.id == widget.selectedId,
                            disabledReason: blocked ? 'Rupture de stock' : null,
                            onTap: blocked
                                ? null
                                : () =>
                                      Navigator.of(context).pop(row.product.id),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
