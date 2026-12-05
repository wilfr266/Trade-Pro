import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../movements/presentation/movement_tile.dart';
import '../application/stock_catalog.dart';
import 'product_archive.dart';
import 'product_image.dart';
import 'product_photo_action.dart';

class ProductDetailPage extends ConsumerWidget {
  const ProductDetailPage({required this.productId, super.key});

  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final product = snapshot.products[productId];
        if (product == null) {
          return const PageLayout(
            title: 'Produit',
            backTo: '/stock',
            children: [
              AppEmptyState(
                icon: Icons.search_off,
                title: 'Produit introuvable',
                message: 'Ce produit n’existe pas ou n’est plus disponible.',
              ),
            ],
          );
        }
        final row = productRow(snapshot, product);
        final category = snapshot.categories[product.categoryId]?.name;
        final query = '?produit=${product.id}';
        return PageLayout(
          title: product.name,
          subtitle: product.sku == null ? null : 'Réf. ${product.sku}',
          backTo: '/stock',
          actions: [
            if (!product.isActive)
              AppButton(
                key: const ValueKey('product-restore'),
                label: 'Restaurer',
                icon: Icons.restore,
                onPressed: () =>
                    restoreProduct(context, ref, product, thenGo: '/stock'),
              )
            else ...[
              AppButton(
                key: const ValueKey('product-edit'),
                label: 'Modifier',
                icon: Icons.edit_outlined,
                variant: AppButtonVariant.secondary,
                onPressed: () => context.go('/stock/${product.id}/modifier'),
              ),
              AppButton(
                key: const ValueKey('product-photo'),
                label:
                    product.imagePath == null && product.localImagePath == null
                    ? 'Ajouter une photo'
                    : 'Changer la photo',
                icon: Icons.photo_camera_outlined,
                variant: AppButtonVariant.secondary,
                onPressed: () => changeProductPhoto(context, ref, product),
              ),
              AppButton(
                label: 'Entrée',
                icon: Icons.move_to_inbox_outlined,
                onPressed: () => context.go('/mouvements/entree$query'),
              ),
              AppButton(
                label: 'Sortie',
                icon: Icons.outbox_outlined,
                variant: AppButtonVariant.secondary,
                onPressed: () => context.go('/mouvements/sortie$query'),
              ),
              AppButton(
                label: 'Pointage',
                icon: Icons.fact_check_outlined,
                variant: AppButtonVariant.secondary,
                onPressed: () => context.go('/mouvements/pointage$query'),
              ),
              AppButton(
                key: const ValueKey('product-delete'),
                label: 'Supprimer',
                icon: Icons.delete_outline,
                variant: AppButtonVariant.danger,
                onPressed: () =>
                    confirmDeleteProduct(context, ref, snapshot, product),
              ),
            ],
          ],
          children: [
            if (!product.isActive) ...[
              AppCard(
                key: const ValueKey('product-archived-banner'),
                child: Row(
                  children: [
                    const Icon(
                      Icons.inventory_2_outlined,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    const Expanded(
                      child: Text(
                        'Produit supprimé du catalogue : il n’est plus proposé '
                        'à la vente. Son historique reste consultable.',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
            LayoutBuilder(
              builder: (context, constraints) {
                final info = _InfoCard(
                  photoStatus: snapshot.photoStatusOf(product.id),
                  row: row,
                  category: category,
                  purchasePrice: product.purchasePrice,
                  sellingPrice: product.sellingPrice,
                );
                final sizes = _SizesCard(row: row, snapshot: snapshot);
                if (constraints.maxWidth < 800) {
                  return Column(
                    children: [
                      info,
                      const SizedBox(height: AppSpacing.lg),
                      sizes,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: info),
                    const SizedBox(width: AppSpacing.lg),
                    Expanded(child: sizes),
                  ],
                );
              },
            ),
            const SizedBox(height: AppSpacing.xl),
            const AppSectionHeader(title: 'Historique des mouvements'),
            _History(snapshot: snapshot, productId: product.id),
          ],
        );
      },
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.photoStatus,
    required this.row,
    required this.category,
    required this.purchasePrice,
    required this.sellingPrice,
  });

  final PhotoSyncStatus photoStatus;
  final ProductStockRow row;
  final String? category;
  final num purchasePrice;
  final num sellingPrice;

  @override
  Widget build(BuildContext context) {
    final product = row.product;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                children: [
                  ProductImage(
                    path: product.imagePath,
                    localPath: product.localImagePath,
                    name: product.name,
                    radius: AppSpacing.radiusLg,
                    size: MediaQuery.sizeOf(context).width < 600 ? 112 : 176,
                  ),
                  if (photoStatus != PhotoSyncStatus.none) ...[
                    const SizedBox(height: AppSpacing.xs),
                    AppBadge(
                      key: const ValueKey('photo-status'),
                      label: switch (photoStatus) {
                        PhotoSyncStatus.pending => 'Photo en attente',
                        PhotoSyncStatus.sent => 'Photo envoyée',
                        PhotoSyncStatus.failed => 'Échec d’envoi',
                        PhotoSyncStatus.none => '',
                      },
                      tone: switch (photoStatus) {
                        PhotoSyncStatus.pending => AppTone.warning,
                        PhotoSyncStatus.sent => AppTone.success,
                        _ => AppTone.danger,
                      },
                    ),
                  ],
                ],
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (category != null) AppBadge(label: category!),
                    if (product.description != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Text(product.description!),
                    ],
                    if (product.barcode != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Code-barres : ${product.barcode}',
                        style: const TextStyle(color: AppColors.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: AppSpacing.xl),
          _Line('Prix d’achat', AppFormat.money(purchasePrice)),
          _Line('Prix de vente', AppFormat.money(sellingPrice)),
          if (row.unit != null)
            _Line('Unité', '${row.unit!.name} (${row.unit!.abbreviation})'),
          if (product.brand != null) _Line('Marque', product.brand!),
          for (final attribute in product.attributes)
            _Line(attribute.label, attribute.value),
          _Line(
            'Quantité totale',
            quantityWithUnit(row.totalQuantity, row.unit, AppFormat.quantity),
          ),
          _Line(
            'Valeur du stock (coût moyen pondéré)',
            AppFormat.money(row.stockValue),
          ),
          if (product.minimumStock > 0)
            _Line(
              'Seuil d’alerte',
              quantityWithUnit(
                product.minimumStock,
                row.unit,
                AppFormat.quantity,
              ),
            ),
          if (row.isLowStock)
            const Padding(
              padding: EdgeInsets.only(top: AppSpacing.sm),
              child: AppBadge(
                label: 'Stock faible',
                tone: AppTone.warning,
                icon: Icons.warning_amber,
              ),
            ),
        ],
      ),
    );
  }
}

class _SizesCard extends StatelessWidget {
  const _SizesCard({required this.row, required this.snapshot});

  final ProductStockRow row;
  final ShopSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      key: const ValueKey('sizes-card'),
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            child: Text(
              row.hasSizes ? 'Quantités par variante' : 'Quantité',
              style: theme.textTheme.titleSmall,
            ),
          ),
          for (final size in row.variants)
            ListTile(
              key: ValueKey('size-${size.variant.id}'),
              title: Text(size.variant.label),
              subtitle: Text(
                'Coût moyen ${AppFormat.money(snapshot.balances[size.variant.id]?.averageCost ?? 0)}',
              ),
              trailing: Text(
                AppFormat.quantity(size.quantity),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: size.quantity <= 0 ? AppColors.danger : null,
                ),
              ),
            ),
          const Divider(),
          ListTile(
            title: const Text(
              'Total',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            trailing: Text(
              AppFormat.quantity(row.totalQuantity),
              key: const ValueKey('total-quantity'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _History extends StatelessWidget {
  const _History({required this.snapshot, required this.productId});

  final ShopSnapshot snapshot;
  final String productId;

  @override
  Widget build(BuildContext context) {
    final movements = snapshot.movements
        .where((movement) => movement.productId == productId)
        .take(50)
        .toList();
    if (movements.isEmpty) {
      return const AppCard(child: Text('Aucun mouvement pour ce produit.'));
    }
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        children: [
          for (final movement in movements)
            MovementTile(
              movement: movement,
              snapshot: snapshot,
              showProduct: false,
            ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
