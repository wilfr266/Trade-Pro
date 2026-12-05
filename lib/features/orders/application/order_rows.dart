import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../domain/order_board.dart';

class OrderRow {
  const OrderRow({
    required this.order,
    required this.bucket,
    required this.status,
    this.customer,
  });

  final Order order;
  final Customer? customer;
  final OrderBucket bucket;
  final OrderStatus status;
}

OrderStatus parseOrderStatus(String value) =>
    OrderStatus.values.where((s) => s.name == value).firstOrNull ??
    OrderStatus.pending;

String orderStatusLabel(OrderStatus status) => switch (status) {
  OrderStatus.pending => 'En attente',
  OrderStatus.confirmed => 'Confirmée',
  OrderStatus.ready => 'Prête',
  OrderStatus.delivered => 'Livrée',
  OrderStatus.cancelled => 'Annulée',
};

/// Commandes classées selon la règle du Tome 2 (`classifyOrder`).
/// Tri : dates prévues croissantes, sauf livrées et annulées (plus récentes
/// d'abord). [query] filtre sur la référence, le nom ou le téléphone.
List<OrderRow> orderRows(
  ShopSnapshot snapshot,
  DateTime today, {
  OrderBucket? bucket,
  String query = '',
  String? customerId,
}) {
  final needle = query.trim().toLowerCase();
  final digits = needle.replaceAll(RegExp('[^0-9]'), '');
  final rows = <OrderRow>[];
  for (final order in snapshot.orders.values) {
    if (customerId != null && order.customerId != customerId) continue;
    final status = parseOrderStatus(order.status);
    final rowBucket = classifyOrder(
      status: status,
      dueDate: order.dueDate,
      today: today,
    );
    if (bucket != null && rowBucket != bucket) continue;
    final customer = snapshot.customers[order.customerId];
    if (needle.isNotEmpty) {
      final phone = customer?.phone?.replaceAll(RegExp('[^0-9]'), '') ?? '';
      final matches =
          (order.documentNumber?.toLowerCase().contains(needle) ?? false) ||
          (customer?.name.toLowerCase().contains(needle) ?? false) ||
          (digits.length >= 3 && phone.contains(digits));
      if (!matches) continue;
    }
    rows.add(
      OrderRow(
        order: order,
        bucket: rowBucket,
        status: status,
        customer: customer,
      ),
    );
  }
  final far = DateTime(9999);
  bool closed(OrderRow row) =>
      row.bucket == OrderBucket.delivered ||
      row.bucket == OrderBucket.cancelled;
  rows.sort((a, b) {
    if (closed(a) != closed(b)) return closed(a) ? 1 : -1;
    if (closed(a)) {
      return (b.order.orderDate ?? far).compareTo(a.order.orderDate ?? far);
    }
    return (a.order.dueDate ?? far).compareTo(b.order.dueDate ?? far);
  });
  return rows;
}
