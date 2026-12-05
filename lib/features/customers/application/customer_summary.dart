import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../domain/customer_contact.dart';

class CustomerSummary {
  const CustomerSummary({
    required this.customer,
    required this.ordersCount,
    required this.openOrdersCount,
    required this.salesCount,
    required this.purchases,
    required this.paid,
    required this.due,
    required this.lastActivity,
  });

  final Customer customer;
  final int ordersCount;
  final int openOrdersCount;

  /// Ventes non annulées.
  final int salesCount;

  /// Total des achats nets (ventes non annulées, retours déduits).
  final num purchases;

  /// Encaissé sur ces ventes.
  final num paid;

  /// Reste à payer.
  final num due;
  final DateTime? lastActivity;
}

CustomerSummary summarizeCustomer(ShopSnapshot snapshot, Customer customer) {
  final allSales = snapshot.salesOfCustomer(customer.id);
  final sales = allSales.where((s) => s.isValidated);
  final orders = snapshot.ordersOfCustomer(customer.id);
  final dates = <DateTime>[
    for (final s in allSales) s.saleDate,
    for (final o in orders) ?o.orderDate,
    for (final s in allSales)
      for (final p in snapshot.paymentsOfSale(s.id)) p.paidAt,
    for (final o in orders)
      for (final p in snapshot.paymentsOfOrder(o.id)) p.paidAt,
  ]..sort();
  return CustomerSummary(
    customer: customer,
    ordersCount: orders.length,
    openOrdersCount: orders.where((o) => o.isOpen).length,
    salesCount: sales.length,
    purchases: sales.fold<num>(
      0,
      (sum, s) => sum + s.totalAmount - s.returnedAmount,
    ),
    paid: sales.fold<num>(0, (sum, s) => sum + s.paidAmount),
    due: sales.fold<num>(0, (sum, s) => sum + s.balanceDue),
    lastActivity: dates.isEmpty ? null : dates.last,
  );
}

enum CustomerSort {
  due('Montant dû'),
  name('Nom'),
  purchases('Total des achats'),
  activity('Dernière activité');

  const CustomerSort(this.label);

  final String label;
}

List<CustomerSummary> customerSummaries(
  ShopSnapshot snapshot, {
  String query = '',
  CustomerSort sort = CustomerSort.due,
}) {
  final needle = query.trim().toLowerCase();
  final digits = needle.replaceAll(RegExp('[^0-9]'), '');
  final rows = [
    for (final customer in snapshot.customers.values)
      if (customer.isActive &&
          (needle.isEmpty ||
              customer.name.toLowerCase().contains(needle) ||
              (digits.isNotEmpty &&
                  (customer.phone?.replaceAll(RegExp('[^0-9]'), '') ?? '')
                      .contains(digits))))
        summarizeCustomer(snapshot, customer),
  ];
  final far = DateTime(1970);
  rows.sort(
    (a, b) => switch (sort) {
      CustomerSort.due =>
        b.due.compareTo(a.due) != 0
            ? b.due.compareTo(a.due)
            : a.customer.name.toLowerCase().compareTo(
                b.customer.name.toLowerCase(),
              ),
      CustomerSort.name => a.customer.name.toLowerCase().compareTo(
        b.customer.name.toLowerCase(),
      ),
      CustomerSort.purchases => b.purchases.compareTo(a.purchases),
      CustomerSort.activity => (b.lastActivity ?? far).compareTo(
        a.lastActivity ?? far,
      ),
    },
  );
  return rows;
}

/// Doublon probable : même numéro (normalisé) ou même nom (casse ignorée).
Customer? findDuplicateCustomer(
  ShopSnapshot snapshot, {
  required String name,
  String? phone,
  String? excludeId,
}) {
  final normalizedPhone = normalizePhone(phone);
  final normalizedName = name.trim().toLowerCase();
  for (final customer in snapshot.customers.values) {
    if (customer.id == excludeId || !customer.isActive) continue;
    if (normalizedPhone != null &&
        normalizePhone(customer.phone) == normalizedPhone) {
      return customer;
    }
    if (customer.name.trim().toLowerCase() == normalizedName) return customer;
  }
  return null;
}

/// Validation d'un numéro saisi (facultatif) : au moins 8 chiffres utiles.
String? validatePhone(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  if (RegExp(r'[^0-9+\s.\-()]').hasMatch(value)) {
    return 'Utilisez uniquement des chiffres.';
  }
  return normalizePhone(value) == null ? 'Numéro de téléphone invalide.' : null;
}
