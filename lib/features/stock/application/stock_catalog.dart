import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';

enum StockAvailability {
  all('Tous'),
  inStock('En stock'),
  low('Stock faible'),
  out('Rupture');

  const StockAvailability(this.label);

  final String label;
}

enum StockSort {
  name('Nom'),
  newest('Plus récents'),
  priceAsc('Prix croissant'),
  priceDesc('Prix décroissant'),
  quantityAsc('Quantité croissante'),
  quantityDesc('Quantité décroissante');

  const StockSort(this.label);

  final String label;
}

class VariantStockRow {
  const VariantStockRow(this.variant, this.quantity);

  final ProductVariant variant;
  final num quantity;
}

/// Quantité suivie de l'abréviation de l'unité (« 25 btl », « 2,5 m ») ;
/// sans unité, la quantité seule (comptage à la pièce).
String quantityWithUnit(
  num quantity,
  ProductUnit? unit,
  String Function(num) format,
) => unit == null
    ? format(quantity)
    : '${format(quantity)} ${unit.abbreviation}';

class ProductStockRow {
  const ProductStockRow({
    required this.product,
    required this.variants,
    required this.totalQuantity,
    required this.stockValue,
    required this.isLowStock,
    required this.hasPendingChanges,
    this.unit,
  });

  final Product product;
  final List<VariantStockRow> variants;

  /// Unité de mesure du produit (facultative).
  final ProductUnit? unit;

  /// Somme des variantes actives.
  final num totalQuantity;

  /// Valeur au coût moyen pondéré.
  final num stockValue;
  final bool isLowStock;
  final bool hasPendingChanges;

  /// Vrai si le produit a de vraies variantes (pas seulement « Standard »).
  bool get hasSizes =>
      variants.length > 1 ||
      (variants.length == 1 && !variants.single.variant.isDefault);
}

ProductStockRow productRow(ShopSnapshot snapshot, Product product) =>
    ProductStockRow(
      product: product,
      variants: [
        for (final variant in snapshot.variantsOf(product.id))
          if (variant.isActive)
            VariantStockRow(variant, snapshot.quantityOfVariant(variant.id)),
      ],
      totalQuantity: snapshot.quantityOfProduct(product.id),
      stockValue: snapshot.stockValueOfProduct(product.id),
      isLowStock: snapshot.isLowStock(product.id),
      hasPendingChanges:
          product.syncState == SyncState.pending ||
          snapshot.hasPendingStock(product.id),
      unit: snapshot.unitOf(product.id),
    );

/// Liste filtrée et triée des produits actifs.
List<ProductStockRow> stockRows(
  ShopSnapshot snapshot, {
  String query = '',
  String? categoryId,
  StockAvailability availability = StockAvailability.all,
  StockSort sort = StockSort.name,
}) {
  final needle = query.trim().toLowerCase();
  final rows = [
    for (final product in snapshot.products.values)
      if (product.isActive &&
          (categoryId == null || product.categoryId == categoryId) &&
          (needle.isEmpty ||
              product.name.toLowerCase().contains(needle) ||
              (product.sku?.toLowerCase().contains(needle) ?? false) ||
              (product.brand?.toLowerCase().contains(needle) ?? false) ||
              (product.barcode?.contains(needle) ?? false)))
        productRow(snapshot, product),
  ];
  final filtered = rows.where(
    (row) => switch (availability) {
      StockAvailability.all => true,
      StockAvailability.inStock => row.totalQuantity > 0,
      StockAvailability.low => row.isLowStock && row.totalQuantity > 0,
      StockAvailability.out => row.totalQuantity <= 0,
    },
  );
  int byName(ProductStockRow a, ProductStockRow b) =>
      a.product.name.toLowerCase().compareTo(b.product.name.toLowerCase());
  // Produit pas encore confirmé (sans date serveur) = le plus récent.
  final far = DateTime.utc(9999);
  final sorted = filtered.toList()
    ..sort((a, b) {
      final primary = switch (sort) {
        StockSort.name => byName(a, b),
        StockSort.newest => (b.product.createdAt ?? far).compareTo(
          a.product.createdAt ?? far,
        ),
        StockSort.priceAsc => a.product.sellingPrice.compareTo(
          b.product.sellingPrice,
        ),
        StockSort.priceDesc => b.product.sellingPrice.compareTo(
          a.product.sellingPrice,
        ),
        StockSort.quantityAsc => a.totalQuantity.compareTo(b.totalQuantity),
        StockSort.quantityDesc => b.totalQuantity.compareTo(a.totalQuantity),
      };
      return primary != 0 ? primary : byName(a, b);
    });
  return sorted;
}

class StockOverview {
  const StockOverview({
    required this.activeProducts,
    required this.totalQuantity,
    required this.valueAtCost,
    required this.lowStockProducts,
  });

  final int activeProducts;
  final num totalQuantity;
  final num valueAtCost;
  final int lowStockProducts;
}

StockOverview stockOverview(ShopSnapshot snapshot) {
  final rows = stockRows(snapshot);
  return StockOverview(
    activeProducts: rows.length,
    totalQuantity: rows.fold<num>(0, (sum, row) => sum + row.totalQuantity),
    valueAtCost: rows.fold<num>(0, (sum, row) => sum + row.stockValue),
    lowStockProducts: rows.where((row) => row.isLowStock).length,
  );
}
