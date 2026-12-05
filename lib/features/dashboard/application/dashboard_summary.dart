import '../../../core/utils/formatters.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../../movements/application/movement_types.dart';
import '../../orders/application/order_rows.dart';
import '../../orders/domain/order_board.dart';
import '../../reports/application/snapshot_financials.dart';
import '../../reports/domain/financial_summary.dart';
import '../../reports/domain/report_period.dart';
import '../../stock/application/stock_catalog.dart';

enum ActivityKind { entry, exit, sale, payment, expense }

class ActivityEntry {
  const ActivityEntry({
    required this.kind,
    required this.title,
    required this.date,
    required this.syncState,
    this.detail,
    this.amount,
  });

  final ActivityKind kind;
  final String title;
  final String? detail;
  final num? amount;
  final DateTime date;
  final SyncState syncState;
}

/// Point d'un graphique : libellé court et valeur réelle.
class ChartPoint {
  const ChartPoint(this.label, this.value, {this.secondary, this.caption});

  final String label;
  final num value;

  /// Seconde série (ex. dépenses face aux encaissements).
  final num? secondary;
  final String? caption;
}

class DashboardSummary {
  const DashboardSummary({
    required this.today,
    required this.yesterday,
    required this.month,
    required this.monthUnitsSold,
    required this.monthProductReferencesSold,
    required this.previousMonth,
    required this.outOfStockProducts,
    required this.dailySales,
    required this.monthlyCash,
    required this.stockByCategory,
    required this.topProducts,
    required this.stock,
    required this.receivables,
    required this.ordersDueToday,
    required this.ordersLate,
    required this.ordersUpcoming,
    required this.recentActivity,
    required this.includesPendingOperations,
  });

  final FinancialSummary today;
  final FinancialSummary yesterday;
  final FinancialSummary month;
  final num monthUnitsSold;
  final int monthProductReferencesSold;
  final FinancialSummary previousMonth;

  /// Produits actifs sans stock.
  final int outOfStockProducts;

  /// Chiffre d'affaires des 14 derniers jours (du plus ancien au plus récent).
  final List<ChartPoint> dailySales;

  /// Encaissements (valeur) et dépenses (secondaire) des 6 derniers mois.
  final List<ChartPoint> monthlyCash;

  /// Valeur du stock au coût moyen, par catégorie (décroissante).
  final List<ChartPoint> stockByCategory;

  /// Produits les plus vendus sur 30 jours (quantités, ventes validées).
  final List<ChartPoint> topProducts;
  final StockOverview stock;

  /// Restant dû par les clients, toutes ventes confondues.
  final num receivables;
  final List<OrderRow> ordersDueToday;
  final List<OrderRow> ordersLate;
  final List<OrderRow> ordersUpcoming;
  final List<ActivityEntry> recentActivity;
  final bool includesPendingOperations;

  int get ordersToDeliver => ordersDueToday.length + ordersLate.length;
}

DashboardSummary buildDashboard(ShopSnapshot snapshot, DateTime now) {
  List<OrderRow> bucket(OrderBucket value) =>
      orderRows(snapshot, now, bucket: value);

  final today = DateTime(now.year, now.month, now.day);
  final days = [
    for (var offset = 13; offset >= 0; offset--)
      DateTime(today.year, today.month, today.day - offset),
  ];
  final months = [
    for (var offset = 5; offset >= 0; offset--)
      ReportPeriod.month(today.year, today.month - offset),
  ];
  final yesterday = DateTime(today.year, today.month, today.day - 1);
  final periods = [
    for (final day in days) ReportPeriod.day(day),
    ReportPeriod.day(yesterday),
    ...months,
    ReportPeriod.previousMonth(now),
  ];
  // Un seul passage sur les données pour toutes les périodes.
  final summaries = summarizePeriods(snapshot, periods);
  final daily = summaries.sublist(0, days.length);
  final yesterdaySummary = summaries[days.length];
  final monthly = summaries.sublist(days.length + 1, days.length + 1 + 6);
  final previousMonth = summaries.last;
  final rows = stockRows(snapshot);
  final monthPeriod = ReportPeriod.month(now.year, now.month);

  return DashboardSummary(
    today: daily.last,
    yesterday: yesterdaySummary,
    month: monthly.last,
    monthUnitsSold: unitsSoldInPeriod(snapshot, monthPeriod),
    monthProductReferencesSold: productReferencesSoldInPeriod(
      snapshot,
      monthPeriod,
    ),
    previousMonth: previousMonth,
    stock: stockOverview(snapshot),
    outOfStockProducts: rows.where((row) => row.totalQuantity <= 0).length,
    receivables: totalReceivables(snapshot),
    ordersDueToday: bucket(OrderBucket.today),
    ordersLate: bucket(OrderBucket.late),
    ordersUpcoming: bucket(OrderBucket.upcoming),
    recentActivity: recentActivity(snapshot),
    includesPendingOperations: hasPendingFinancialOperations(snapshot),
    dailySales: [
      for (final (index, day) in days.indexed)
        ChartPoint(
          '${day.day}',
          daily[index].revenue,
          caption: AppFormat.date(day),
        ),
    ],
    monthlyCash: [
      for (final (index, period) in months.indexed)
        ChartPoint(
          AppFormat.shortMonth(period.from),
          monthly[index].cashIn,
          secondary: monthly[index].expenses,
          caption: AppFormat.monthYear(period.from),
        ),
    ],
    stockByCategory: _stockByCategory(snapshot, rows),
    topProducts: topSellingProducts(snapshot, now),
  );
}

num unitsSoldInPeriod(ShopSnapshot snapshot, ReportPeriod period) {
  var units = 0.0;
  for (final sale in snapshot.sales.values) {
    if (!sale.isValidated || sale.isCancelled) continue;
    if (!period.containsDay(sale.saleDate)) continue;
    for (final item in sale.items) {
      units += item.quantity.toDouble();
    }
  }
  return units;
}

int productReferencesSoldInPeriod(ShopSnapshot snapshot, ReportPeriod period) {
  final references = <String>{};
  for (final sale in snapshot.sales.values) {
    if (!sale.isValidated || sale.isCancelled) continue;
    if (!period.containsDay(sale.saleDate)) continue;
    for (final item in sale.items) {
      references.add(item.productId);
    }
  }
  return references.length;
}

List<ChartPoint> _stockByCategory(
  ShopSnapshot snapshot,
  List<ProductStockRow> rows,
) {
  final values = <String?, num>{};
  for (final row in rows) {
    final key = row.product.categoryId;
    values[key] = (values[key] ?? 0) + row.stockValue;
  }
  final points = [
    for (final MapEntry(:key, :value) in values.entries)
      if (value > 0)
        ChartPoint(snapshot.categories[key]?.name ?? 'Sans catégorie', value),
  ]..sort((a, b) => b.value.compareTo(a.value));
  return points.take(6).toList(growable: false);
}

/// Quantités vendues par produit sur les [days] derniers jours (ventes
/// validées, hors ventes annulées).
List<ChartPoint> topSellingProducts(
  ShopSnapshot snapshot,
  DateTime now, {
  int days = 30,
  int limit = 5,
}) {
  final from = DateTime(now.year, now.month, now.day - (days - 1));
  final quantities = <String, num>{};
  final revenue = <String, num>{};
  for (final sale in snapshot.sales.values) {
    if (!sale.isValidated || sale.isCancelled) continue;
    if (sale.saleDate.isBefore(from)) continue;
    for (final item in sale.items) {
      quantities[item.productId] =
          (quantities[item.productId] ?? 0) + item.quantity;
      revenue[item.productId] = (revenue[item.productId] ?? 0) + item.lineTotal;
    }
  }
  final points = [
    for (final MapEntry(:key, :value) in quantities.entries)
      ChartPoint(
        snapshot.products[key]?.name ?? 'Produit',
        value,
        caption: AppFormat.money(revenue[key] ?? 0),
      ),
  ]..sort((a, b) => b.value.compareTo(a.value));
  return points.take(limit).toList(growable: false);
}

/// Dernières opérations : entrées, sorties, ventes, paiements et dépenses.
List<ActivityEntry> recentActivity(ShopSnapshot snapshot, {int limit = 8}) {
  final entries = <ActivityEntry>[];
  for (final movement in snapshot.movements) {
    final info = movementTypeInfo(movement.type);
    if (info.group == MovementGroup.sale) continue;
    final product = snapshot.products[movement.productId]?.name ?? 'Produit';
    final size = snapshot.variants[movement.variantId];
    entries.add(
      ActivityEntry(
        kind: info.isIncoming ? ActivityKind.entry : ActivityKind.exit,
        title: info.label,
        detail: size == null || size.isDefault
            ? product
            : '$product · ${size.label}',
        date: movement.occurredAt,
        syncState: movement.syncState,
      ),
    );
  }
  for (final sale in snapshot.sales.values) {
    if (!sale.isValidated && !sale.isCancelled) continue;
    entries.add(
      ActivityEntry(
        kind: ActivityKind.sale,
        title: sale.isCancelled ? 'Vente annulée' : 'Vente',
        detail: sale.documentNumber,
        amount: sale.totalAmount,
        date: sale.saleDate,
        syncState: sale.syncState,
      ),
    );
  }
  for (final payment in snapshot.payments) {
    final sale = snapshot.sales[payment.saleId];
    // Le paiement saisi avec la vente est déjà représenté par la vente.
    final paidWithSale =
        sale != null &&
        payment.paidAt.difference(sale.saleDate).inMinutes.abs() < 1;
    if (paidWithSale || payment.purchaseId != null) continue;
    entries.add(
      ActivityEntry(
        kind: ActivityKind.payment,
        title: payment.isRefund ? 'Remboursement' : 'Paiement reçu',
        detail: sale?.documentNumber,
        amount: payment.amount,
        date: payment.paidAt,
        syncState: payment.syncState,
      ),
    );
  }
  for (final expense in snapshot.expenses.values) {
    if (expense.isCancelled) continue;
    entries.add(
      ActivityEntry(
        kind: ActivityKind.expense,
        title: 'Dépense',
        detail: expense.label,
        amount: expense.amount,
        date: expense.date,
        syncState: expense.syncState,
      ),
    );
  }
  entries.sort((a, b) => b.date.compareTo(a.date));
  return entries.take(limit).toList(growable: false);
}
