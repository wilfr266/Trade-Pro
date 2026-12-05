import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/widgets/sync_indicators.dart';
import '../application/movement_types.dart';

/// Ligne de mouvement : produit, type, quantité signée, date, motif, statut.
class MovementTile extends StatelessWidget {
  const MovementTile({
    required this.movement,
    required this.snapshot,
    this.showProduct = true,
    super.key,
  });

  final StockMovement movement;
  final ShopSnapshot snapshot;
  final bool showProduct;

  @override
  Widget build(BuildContext context) {
    final info = movementTypeInfo(movement.type);
    final product = snapshot.products[movement.productId]?.name ?? 'Produit';
    final size = snapshot.variants[movement.variantId];
    final sizeLabel = size == null || size.isDefault ? null : size.label;
    final signed = info.isIncoming ? movement.quantity : -movement.quantity;
    final title = showProduct
        ? [product, ?sizeLabel].join(' · ')
        : (sizeLabel == null ? info.label : '${info.label} · $sizeLabel');
    return ListTile(
      leading: Icon(
        info.isIncoming ? Icons.south_west : Icons.north_east,
        color: info.isIncoming ? AppColors.success : AppColors.warning,
      ),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (showProduct) info.label,
          AppFormat.dateTime(movement.occurredAt),
          ?movement.notes,
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PendingBadge(state: movement.syncState),
          const SizedBox(width: 8),
          Text(
            AppFormat.signedQuantity(signed),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: info.isIncoming ? AppColors.success : AppColors.text,
            ),
          ),
        ],
      ),
    );
  }
}
