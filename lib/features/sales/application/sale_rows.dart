import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../../reports/domain/report_period.dart';

enum SalePeriod {
  today('Aujourd’hui'),
  week('Cette semaine'),
  month('Ce mois'),
  custom('Période'),
  all('Toutes');

  const SalePeriod(this.label);

  final String label;
}

enum SaleStatusFilter {
  all('Toutes'),
  paid('Payées'),
  partial('Partiellement payées'),
  credit('À crédit'),
  cancelled('Annulées');

  const SaleStatusFilter(this.label);

  final String label;
}

/// Bornes d'une période ; la semaine commence le lundi.
ReportPeriod? salePeriodRange(
  SalePeriod period,
  DateTime today, {
  ReportPeriod? custom,
}) => switch (period) {
  SalePeriod.today => ReportPeriod.day(today),
  SalePeriod.week => ReportPeriod(
    today.subtract(Duration(days: today.weekday - 1)),
    today,
  ),
  SalePeriod.month => ReportPeriod.currentMonth(today),
  SalePeriod.custom => custom,
  SalePeriod.all => null,
};

bool matchesSaleStatus(Sale sale, SaleStatusFilter filter) => switch (filter) {
  SaleStatusFilter.all => true,
  SaleStatusFilter.paid => sale.status == 'paid',
  SaleStatusFilter.partial => sale.status == 'partially_paid',
  // Vente validée sans aucun encaissement.
  SaleStatusFilter.credit => sale.status == 'validated' && sale.balanceDue > 0,
  SaleStatusFilter.cancelled => sale.isCancelled,
};

List<Sale> saleHistory(
  ShopSnapshot snapshot,
  DateTime today, {
  SalePeriod period = SalePeriod.today,
  ReportPeriod? custom,
  SaleStatusFilter status = SaleStatusFilter.all,
  String? customerId,
}) {
  final range = salePeriodRange(period, today, custom: custom);
  bool inRange(DateTime date) {
    if (range == null) return true;
    return range.containsDay(date);
  }

  return snapshot.sales.values
      .where(
        (sale) =>
            (sale.isValidated || sale.isCancelled) &&
            (customerId == null || sale.customerId == customerId) &&
            inRange(sale.saleDate) &&
            matchesSaleStatus(sale, status),
      )
      .toList()
    ..sort((a, b) => b.saleDate.compareTo(a.saleDate));
}

String saleStatusLabel(Sale sale) => switch (sale.status) {
  'paid' => 'Payée',
  'partially_paid' => 'Partiellement payée',
  'validated' => sale.balanceDue > 0 ? 'À crédit' : 'Validée',
  'cancelled' => 'Annulée',
  _ => sale.status,
};

/// Paiements et remboursements d'une vente, du plus ancien au plus récent.
List<Payment> paymentsOfSale(ShopSnapshot snapshot, String saleId) =>
    [...snapshot.paymentsOfSale(saleId)]
      ..sort((a, b) => a.paidAt.compareTo(b.paidAt));

/// Paiements d'une commande (avances, solde à la livraison, remboursements).
List<Payment> paymentsOfOrder(ShopSnapshot snapshot, String orderId) =>
    [...snapshot.paymentsOfOrder(orderId)]
      ..sort((a, b) => a.paidAt.compareTo(b.paidAt));
