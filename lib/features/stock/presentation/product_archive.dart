import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import 'product_image.dart';

/// Produits retirés du catalogue (« supprimés »), triés par nom.
///
/// Un produit n'est jamais effacé : ventes, mouvements, commandes et bilans
/// passés le référencent. Il est désactivé (`is_active = false`) et peut être
/// restauré à tout moment.
List<Product> archivedProducts(ShopSnapshot snapshot) =>
    snapshot.products.values.where((p) => !p.isActive).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

/// Commandes en cours contenant ce produit : leur livraison serait refusée
/// par le serveur si le produit était retiré (`product_unavailable`).
List<Order> openOrdersWith(ShopSnapshot snapshot, String productId) => [
  for (final order in snapshot.orders.values)
    if (order.isOpen && order.items.any((item) => item.productId == productId))
      order,
];

/// Retire un produit du catalogue après confirmation. Refusé tant qu'une
/// commande en cours le contient.
Future<void> confirmDeleteProduct(
  BuildContext context,
  WidgetRef ref,
  ShopSnapshot snapshot,
  Product product,
) async {
  final orders = openOrdersWith(snapshot, product.id);
  if (orders.isNotEmpty) {
    await showDialog<void>(
      context: context,
      builder: (context) => AppDialog(
        key: const ValueKey('delete-blocked'),
        title: 'Suppression impossible',
        content: Text(
          '« ${product.name} » figure dans ${orders.length} commande(s) en '
          'cours (${orders.map((o) => o.documentNumber ?? 'en attente').join(', ')}). '
          'Livrez ou annulez ces commandes, puis supprimez le produit.',
        ),
        actions: [
          AppButton(
            label: 'Compris',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
    return;
  }
  final quantity = snapshot.quantityOfProduct(product.id);
  final value = snapshot.stockValueOfProduct(product.id);
  final confirmed = await showAppConfirmDialog(
    context,
    title: 'Supprimer « ${product.name} » ?',
    message:
        'Le produit ne sera plus proposé dans le catalogue, les ventes, les '
        'commandes et les entrées. Ses ventes, mouvements et bilans passés '
        'sont conservés. Vous pourrez le restaurer depuis « Produits '
        'supprimés ».',
    confirmLabel: 'Supprimer',
    isDestructive: true,
    details: quantity == 0
        ? null
        : Text(
            key: const ValueKey('delete-stock-warning'),
            'Il reste ${AppFormat.quantity(quantity)} en stock '
            '(${AppFormat.money(value)}). Ce stock ne sera plus compté dans '
            'la valeur du catalogue. Pour le sortir proprement (perte, retour '
            'fournisseur…), faites d’abord une sortie de stock.',
            style: const TextStyle(color: AppColors.warning),
          ),
  );
  if (!confirmed || !context.mounted) return;
  await submitOperation(
    context,
    ref,
    BusinessOperations.updateProduct(
      productId: product.id,
      fields: const {'is_active': false},
    ),
    successMessage:
        'Produit supprimé du catalogue. Son historique est conservé.',
    thenGo: '/stock',
  );
}

Future<void> restoreProduct(
  BuildContext context,
  WidgetRef ref,
  Product product, {
  String? thenGo,
}) => submitOperation(
  context,
  ref,
  BusinessOperations.updateProduct(
    productId: product.id,
    fields: const {'is_active': true},
  ),
  successMessage: '« ${product.name} » est de nouveau dans le catalogue.',
  thenGo: thenGo,
);

/// Liste des produits supprimés, avec restauration.
class ArchivedProductsPage extends ConsumerWidget {
  const ArchivedProductsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final products = archivedProducts(snapshot);
        return PageLayout(
          title: 'Produits supprimés',
          subtitle: 'Retirés du catalogue ; leur historique est conservé.',
          backTo: '/stock',
          children: [
            if (products.isEmpty)
              const AppEmptyState(
                icon: Icons.inventory_2_outlined,
                title: 'Aucun produit supprimé',
                message: 'Les produits retirés du catalogue apparaîtront ici.',
              )
            else
              AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final (index, product) in products.indexed) ...[
                      if (index > 0) const Divider(height: 1, indent: 88),
                      _ArchivedRow(
                        key: ValueKey('archived-${product.id}'),
                        product: product,
                        quantity: snapshot.quantityOfProduct(product.id),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ArchivedRow extends ConsumerWidget {
  const _ArchivedRow({
    required this.product,
    required this.quantity,
    super.key,
  });

  final Product product;
  final num quantity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => context.go('/stock/${product.id}'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            ProductImage(
              path: product.imagePath,
              localPath: product.localImagePath,
              name: product.name,
              size: 56,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    style: theme.textTheme.titleSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${AppFormat.quantity(quantity)} en stock',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            TextButton.icon(
              key: ValueKey('restore-${product.id}'),
              onPressed: () => restoreProduct(context, ref, product),
              icon: const Icon(Icons.restore),
              label: const Text('Restaurer'),
            ),
          ],
        ),
      ),
    );
  }
}
