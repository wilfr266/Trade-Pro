/// Règles de stock reproduites côté client pour l'affichage hors ligne.
/// La valeur de référence reste celle calculée par PostgreSQL.
library;

/// Solde d'une variante valorisé au coût moyen pondéré (CMP).
class StockPosition {
  const StockPosition({required this.quantity, required this.averageCost});

  final num quantity;
  final num averageCost;

  /// Valeur au coût de valorisation : quantité × CMP.
  num get valueAtCost => _round2(quantity * averageCost);

  /// Entrée de marchandises :
  /// CMP = (valeur actuelle + valeur entrée) / nouvelle quantité.
  StockPosition receive(num entryQuantity, num unitCost) {
    if (entryQuantity <= 0) {
      throw ArgumentError.value(entryQuantity, 'entryQuantity');
    }
    if (unitCost < 0) throw ArgumentError.value(unitCost, 'unitCost');
    final newQuantity = quantity + entryQuantity;
    final newCost = quantity <= 0
        ? unitCost
        : _round2(
            (quantity * averageCost + entryQuantity * unitCost) / newQuantity,
          );
    return StockPosition(quantity: newQuantity, averageCost: newCost);
  }

  /// Sortie (vente, perte…) : le CMP ne change pas.
  StockPosition issue(num outQuantity, {bool allowNegative = false}) {
    if (outQuantity <= 0) throw ArgumentError.value(outQuantity, 'outQuantity');
    final after = quantity - outQuantity;
    if (after < 0 && !allowNegative) throw const InsufficientStock();
    return StockPosition(quantity: after, averageCost: averageCost);
  }
}

class InsufficientStock implements Exception {
  const InsufficientStock();

  @override
  String toString() => 'insufficient_stock';
}

/// Ligne de pointage : stock théorique comparé au stock compté.
class CountLine {
  const CountLine({
    required this.variantId,
    required this.expected,
    required this.counted,
  });

  final String variantId;
  final num expected;
  final num counted;

  /// Écart positif : ajustement positif ; négatif : ajustement négatif.
  num get difference => counted - expected;

  bool get needsAdjustment => difference != 0;
}

/// Stock total d'un produit = somme des quantités de ses tailles.
num totalQuantity(Iterable<num> variantQuantities) =>
    variantQuantities.fold<num>(0, (sum, quantity) => sum + quantity);

/// Stock faible, identique à la vue `v_product_stock` : total du produit au
/// plus égal à son seuil (s'il est > 0), ou une taille sous son propre seuil.
bool isProductLowStock({
  required num productMinimum,
  required List<({num quantity, num? minimum})> variants,
}) {
  final total = totalQuantity(variants.map((v) => v.quantity));
  if (productMinimum > 0 && total <= productMinimum) return true;
  return variants.any((v) => v.minimum != null && v.quantity <= v.minimum!);
}

num _round2(num value) => (value * 100).round() / 100;
