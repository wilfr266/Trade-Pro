/// Libellés et regroupements des types de mouvements du Tome 2.
enum MovementGroup {
  entry('Entrées'),
  exit('Sorties'),
  sale('Ventes'),
  loss('Pertes'),
  damage('Casse'),
  adjustment('Ajustements'),
  returned('Retours');

  const MovementGroup(this.label);

  final String label;
}

class MovementTypeInfo {
  const MovementTypeInfo(this.label, this.group, {required this.isIncoming});

  final String label;
  final MovementGroup group;
  final bool isIncoming;
}

MovementTypeInfo movementTypeInfo(String type) => switch (type) {
  'purchase_receipt' => const MovementTypeInfo(
    'Entrée de marchandises',
    MovementGroup.entry,
    isIncoming: true,
  ),
  'opening_balance' => const MovementTypeInfo(
    'Stock initial',
    MovementGroup.entry,
    isIncoming: true,
  ),
  'sale' => const MovementTypeInfo(
    'Vente',
    MovementGroup.sale,
    isIncoming: false,
  ),
  'loss' => const MovementTypeInfo(
    'Perte',
    MovementGroup.loss,
    isIncoming: false,
  ),
  'damage' => const MovementTypeInfo(
    'Casse',
    MovementGroup.damage,
    isIncoming: false,
  ),
  'internal_use' => const MovementTypeInfo(
    'Usage interne',
    MovementGroup.exit,
    isIncoming: false,
  ),
  'negative_adjustment' => const MovementTypeInfo(
    'Ajustement négatif',
    MovementGroup.adjustment,
    isIncoming: false,
  ),
  'positive_adjustment' => const MovementTypeInfo(
    'Ajustement positif',
    MovementGroup.adjustment,
    isIncoming: true,
  ),
  'customer_return' => const MovementTypeInfo(
    'Retour client',
    MovementGroup.returned,
    isIncoming: true,
  ),
  'supplier_return' => const MovementTypeInfo(
    'Retour fournisseur',
    MovementGroup.returned,
    isIncoming: false,
  ),
  'sale_cancellation' => const MovementTypeInfo(
    'Annulation de vente',
    MovementGroup.returned,
    isIncoming: true,
  ),
  _ => MovementTypeInfo(type, MovementGroup.adjustment, isIncoming: false),
};
