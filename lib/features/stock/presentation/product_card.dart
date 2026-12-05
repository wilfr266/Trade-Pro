import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_inputs.dart';
import '../application/stock_catalog.dart';
import 'product_image.dart';

/// État du stock d'un produit, couleur réservée à son sens.
enum StockStatus {
  available('En stock', AppTone.success, Icons.check_circle_outline),
  low('Stock faible', AppTone.warning, Icons.warning_amber_rounded),
  out('Rupture', AppTone.danger, Icons.remove_circle_outline);

  const StockStatus(this.label, this.tone, this.icon);

  final String label;
  final AppTone tone;
  final IconData icon;

  static StockStatus of(ProductStockRow row) => row.totalQuantity <= 0
      ? StockStatus.out
      : row.isLowStock
      ? StockStatus.low
      : StockStatus.available;
}

/// Quantités par variante, sur une ligne : `S : 5 · M : 10`.
String sizesLabel(ProductStockRow row) => [
  for (final size in row.variants)
    '${size.variant.label} : ${AppFormat.quantity(size.quantity)}',
].join(' · ');

/// Mise en page des grilles de produits : 2 colonnes sur téléphone, 3 à 5
/// sur tablette ; hauteur calculée (photo + informations à la taille de
/// texte choisie) pour éviter tout débordement.
class ProductGridLayout {
  const ProductGridLayout._(this.columns, this.itemExtent);

  factory ProductGridLayout.of(
    BuildContext context,
    double width, {
    double spacing = AppSpacing.md,
  }) {
    final columns = width < 600
        ? 2
        : width < 860
        ? 3
        : width < 1180
        ? 4
        : 5;
    final itemWidth = (width - spacing * (columns - 1)) / columns;
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1, 2);
    // Photo 4:3 + bloc d'informations (nom sur 2 lignes, référence, prix,
    // quantité) proportionnel à la taille du texte.
    final extent = itemWidth * 0.75 + 168 * textScale;
    return ProductGridLayout._(columns, extent);
  }

  final int columns;
  final double itemExtent;

  SliverGridDelegate delegate({double spacing = AppSpacing.md}) =>
      SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisExtent: itemExtent,
        mainAxisSpacing: spacing,
        crossAxisSpacing: spacing,
      );
}

/// Carte illustrée d'un produit (catalogue et sélecteur).
class ProductGridCard extends StatelessWidget {
  const ProductGridCard({
    required this.row,
    required this.onTap,
    this.categoryName,
    this.selected = false,
    this.disabledReason,
    super.key,
  });

  final ProductStockRow row;
  final VoidCallback? onTap;
  final String? categoryName;
  final bool selected;

  /// Raison d'indisponibilité (ex. rupture lors d'une vente) : carte grisée.
  final String? disabledReason;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final product = row.product;
    final status = StockStatus.of(row);
    final dimmed = disabledReason != null;
    final shape = BorderRadius.circular(AppSpacing.radiusLg);
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: [
        product.name,
        if (product.sku != null) 'référence ${product.sku}',
        AppFormat.money(product.sellingPrice),
        '${quantityWithUnit(row.totalQuantity, row.unit, AppFormat.quantity)} en stock',
        ?disabledReason,
      ].join(', '),
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: shape,
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 2 : 1,
          ),
          boxShadow: AppShadows.card,
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Opacity(
              opacity: dimmed ? 0.55 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AspectRatio(
                    aspectRatio: 4 / 3,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ProductImage.fill(
                          path: product.imagePath,
                          localPath: product.localImagePath,
                          name: product.name,
                          radius: 0,
                        ),
                        Positioned(
                          left: 8,
                          bottom: 8,
                          child: _StatusPill(status: status),
                        ),
                        if (selected)
                          const Positioned(
                            top: 8,
                            right: 8,
                            child: CircleAvatar(
                              radius: 14,
                              backgroundColor: AppColors.primary,
                              child: Icon(
                                Icons.check,
                                size: 18,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            product.name,
                            style: theme.textTheme.titleSmall,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [
                              if (product.sku != null) 'Réf. ${product.sku}',
                              ?categoryName,
                            ].join(' · '),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: AppColors.textMuted,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (row.hasSizes)
                            Text(
                              sizesLabel(row),
                              key: ValueKey('sizes-${product.id}'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppColors.navy,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          const Spacer(),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              AppFormat.money(product.sellingPrice),
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: AppColors.navy,
                              ),
                            ),
                          ),
                          Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: quantityWithUnit(
                                    row.totalQuantity,
                                    row.unit,
                                    AppFormat.quantity,
                                  ),
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: status.tone.foreground,
                                  ),
                                ),
                                const TextSpan(text: ' en stock'),
                              ],
                            ),
                            key: ValueKey('qty-${product.id}'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: AppColors.textMuted,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final StockStatus status;

  @override
  Widget build(BuildContext context) {
    if (status == StockStatus.available) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(20),
        boxShadow: AppShadows.card,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(status.icon, size: 14, color: status.tone.foreground),
          const SizedBox(width: 4),
          Text(
            status.label,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: status.tone.foreground),
          ),
        ],
      ),
    );
  }
}

/// Ligne illustrée d'un produit (vue liste du catalogue).
class ProductListRow extends StatelessWidget {
  const ProductListRow({
    required this.row,
    required this.onTap,
    this.categoryName,
    super.key,
  });

  final ProductStockRow row;
  final VoidCallback? onTap;
  final String? categoryName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final product = row.product;
    final status = StockStatus.of(row);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            ProductImage(
              path: product.imagePath,
              localPath: product.localImagePath,
              name: product.name,
              size: 64,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    [
                      if (product.sku != null) 'Réf. ${product.sku}',
                      ?categoryName,
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      AppBadge(
                        label:
                            '${quantityWithUnit(row.totalQuantity, row.unit, AppFormat.quantity)} en stock',
                        tone: status.tone,
                      ),
                      if (row.hasPendingChanges)
                        const AppBadge(
                          label: 'En attente',
                          tone: AppTone.warning,
                          icon: Icons.schedule,
                        ),
                    ],
                  ),
                  if (row.hasSizes) ...[
                    const SizedBox(height: 4),
                    Text(
                      sizesLabel(row),
                      key: ValueKey('sizes-${product.id}'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.navy,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  AppFormat.money(product.sellingPrice),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: AppColors.navy,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Recherche, catégories, disponibilité et tri, communs au catalogue et au
/// sélecteur de produits.
class CatalogFilterBar extends StatelessWidget {
  const CatalogFilterBar({
    required this.categories,
    required this.categoryId,
    required this.availability,
    required this.sort,
    required this.onQuery,
    required this.onCategory,
    required this.onAvailability,
    required this.onSort,
    this.availabilities = StockAvailability.values,
    this.trailing,
    this.autofocus = false,
    super.key,
  });

  final List<(String id, String name)> categories;
  final String? categoryId;
  final StockAvailability availability;
  final StockSort sort;
  final ValueChanged<String> onQuery;
  final ValueChanged<String?> onCategory;
  final ValueChanged<StockAvailability> onAvailability;
  final ValueChanged<StockSort> onSort;
  final List<StockAvailability> availabilities;

  /// Action supplémentaire (bascule grille / liste).
  final Widget? trailing;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: AppSearchField(
                hint: 'Nom, référence ou code-barres',
                onChanged: onQuery,
                autofocus: autofocus,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            _SortButton(sort: sort, onSort: onSort),
            if (trailing != null) ...[
              const SizedBox(width: AppSpacing.xs),
              trailing!,
            ],
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final value in availabilities)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: ChoiceChip(
                    key: ValueKey('availability-${value.name}'),
                    label: Text(value.label),
                    selected: value == availability,
                    onSelected: (_) => onAvailability(value),
                  ),
                ),
              if (categories.isNotEmpty)
                const VerticalDivider(width: 16, indent: 8, endIndent: 8),
              if (categories.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: ChoiceChip(
                    key: const ValueKey('category-all'),
                    label: const Text('Toutes catégories'),
                    selected: categoryId == null,
                    onSelected: (_) => onCategory(null),
                  ),
                ),
              for (final (id, name) in categories)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: ChoiceChip(
                    key: ValueKey('category-$id'),
                    label: Text(name),
                    selected: categoryId == id,
                    onSelected: (_) => onCategory(id),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SortButton extends StatelessWidget {
  const _SortButton({required this.sort, required this.onSort});

  final StockSort sort;
  final ValueChanged<StockSort> onSort;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<StockSort>(
      key: const ValueKey('catalog-sort'),
      tooltip: 'Trier : ${sort.label}',
      initialValue: sort,
      onSelected: onSort,
      itemBuilder: (_) => [
        for (final value in StockSort.values)
          CheckedPopupMenuItem(
            value: value,
            checked: value == sort,
            child: Text(value.label),
          ),
      ],
      child: Container(
        height: AppSpacing.touchTarget + 8,
        width: AppSpacing.touchTarget + 8,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          border: Border.all(color: AppColors.borderStrong),
        ),
        child: const Icon(Icons.sort, color: AppColors.navy),
      ),
    );
  }
}
