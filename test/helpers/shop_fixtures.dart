// Données de démonstration réservées aux tests (jamais embarquées en production).
import 'package:gestion_stock/shared/data/shop_snapshot.dart';
import 'package:gestion_stock/shared/models/cached_entity.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/services/cache_pull_service.dart';

const ownerId = 'owner-1';

/// Construit un cache serveur en mémoire, par type d'entité.
class CacheFixture {
  final Map<String, List<CachedEntity>> rows = {};

  void add(CacheEntityKind kind, Map<String, Object?> payload) {
    final list = rows.putIfAbsent(kind.name, () => []);
    list.removeWhere((entity) => entity.entityId == payload['id']);
    list.add(
      CachedEntity(
        ownerId: ownerId,
        entityType: kind.name,
        entityId: '${payload['id']}',
        serverVersion: '1',
        serverUpdatedAt: DateTime.utc(2026, 11, 1),
        payload: payload,
      ),
    );
  }

  void product(
    String id,
    String name, {
    num purchasePrice = 5000,
    num sellingPrice = 8000,
    num minimumStock = 0,
    String? sku,
    String? categoryId,
    Map<String, num> sizes = const {},
    num standardQuantity = 0,
    num averageCost = 5000,
    String? imagePath,
    String? unitId,
    String? brand,
  }) {
    add(CacheEntityKind.product, {
      'id': id,
      'name': name,
      'sku': sku,
      'category_id': categoryId,
      'image_path': imagePath,
      'purchase_price': purchasePrice,
      'selling_price': sellingPrice,
      'minimum_stock': minimumStock,
      'is_active': true,
      'unit_id': unitId,
      'brand': brand,
    });
    final variants = sizes.isEmpty ? {'Standard': standardQuantity} : sizes;
    var order = 0;
    variants.forEach((label, quantity) {
      final variantId = '$id-$label';
      add(CacheEntityKind.productVariant, {
        'id': variantId,
        'product_id': id,
        'label': label,
        'is_default': sizes.isEmpty,
        'sort_order': order++,
        'is_active': true,
      });
      balance(variantId, id, quantity, averageCost);
    });
  }

  void category(String id, String name, {bool isActive = true}) => add(
    CacheEntityKind.productCategory,
    {'id': id, 'name': name, 'is_active': isActive},
  );

  void unit(String id, String name, String abbreviation, {int decimals = 0}) =>
      add(CacheEntityKind.productUnit, {
        'id': id,
        'name': name,
        'abbreviation': abbreviation,
        'decimal_places': decimals,
        'is_active': true,
      });

  void balance(String variantId, String productId, num quantity, num cost) {
    add(CacheEntityKind.stockBalance, {
      'id': 'balance-$variantId',
      'variant_id': variantId,
      'product_id': productId,
      'quantity': quantity,
      'average_cost': cost,
    });
  }

  void customer(String id, String name, {String? phone}) => add(
    CacheEntityKind.customer,
    {'id': id, 'name': name, 'phone': phone, 'is_active': true},
  );

  void sale(
    String id, {
    required DateTime date,
    required num total,
    required List<
      ({String variantId, String productId, num quantity, num price, num cost})
    >
    items,
    num paid = -1,
    String? customerId,
    String status = '',
  }) {
    final paidAmount = paid < 0 ? total : paid;
    add(CacheEntityKind.sale, {
      'id': id,
      'document_number': 'VTE-$id',
      'status': status.isNotEmpty
          ? status
          : paidAmount >= total
          ? 'paid'
          : paidAmount == 0
          ? 'validated'
          : 'partially_paid',
      'sale_date': date.toUtc().toIso8601String(),
      'customer_id': customerId,
      'subtotal': total,
      'total_amount': total,
      'paid_amount': paidAmount,
      'returned_amount': 0,
      'balance_due': total - paidAmount,
    });
    for (final (index, item) in items.indexed) {
      add(CacheEntityKind.saleItem, {
        'id': '$id-item-$index',
        'sale_id': id,
        'product_id': item.productId,
        'variant_id': item.variantId,
        'quantity': item.quantity,
        'unit_price': item.price,
        'unit_cost': item.cost,
        'line_total': item.quantity * item.price,
      });
    }
    if (paidAmount > 0) {
      add(CacheEntityKind.payment, {
        'id': '$id-payment',
        'sale_id': id,
        'amount': paidAmount,
        'payment_type': 'charge',
        'method': 'cash',
        'status': 'confirmed',
        'paid_at': date.toUtc().toIso8601String(),
      });
    }
  }

  void order(
    String id, {
    required String customerId,
    required DateTime? dueDate,
    required num total,
    String status = 'pending',
    num paid = 0,
    List<({String variantId, String productId, num quantity, num price})>
        items =
        const [],
  }) {
    add(CacheEntityKind.order, {
      'id': id,
      'document_number': 'CMD-$id',
      'customer_id': customerId,
      'status': status,
      'total_amount': total,
      'paid_amount': paid,
      'balance_due': status == 'cancelled' ? 0 : total - paid,
      'order_date': DateTime.utc(2026, 11, 1).toIso8601String(),
      'due_date': dueDate == null
          ? null
          : '${dueDate.year}-${dueDate.month.toString().padLeft(2, '0')}-${dueDate.day.toString().padLeft(2, '0')}',
    });
    for (final (index, item) in items.indexed) {
      add(CacheEntityKind.orderItem, {
        'id': '$id-item-$index',
        'order_id': id,
        'product_id': item.productId,
        'variant_id': item.variantId,
        'quantity': item.quantity,
        'unit_price': item.price,
        'product_name_snapshot': 'Article $index',
      });
    }
    if (paid > 0) {
      add(CacheEntityKind.payment, {
        'id': '$id-advance',
        'order_id': id,
        'amount': paid,
        'payment_type': 'charge',
        'method': 'cash',
        'status': 'confirmed',
        'paid_at': DateTime.utc(2026, 11, 1, 10).toIso8601String(),
      });
    }
  }

  void expense(
    String id,
    String label,
    num amount,
    DateTime date,
  ) => add(CacheEntityKind.expense, {
    'id': id,
    'label': label,
    'amount': amount,
    'expense_date':
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
    'payment_method': 'cash',
    'status': 'recorded',
  });

  ShopSnapshot snapshot({
    List<SyncOperation> operations = const [],
    Map<String, DateTime> passStartedAt = const {},
  }) => ShopSnapshot.build(
    cache: rows,
    operations: operations,
    passStartedAt: passStartedAt,
  );
}

SyncOperation operation(
  String type,
  String entityType,
  String entityId,
  Map<String, Object?> payload, {
  SyncQueueStatus status = SyncQueueStatus.pending,
  DateTime? syncedAt,
  String? id,
}) {
  final now = DateTime.utc(2026, 11, 19, 10);
  return SyncOperation(
    ownerId: ownerId,
    operationId: id ?? '$type-$entityId',
    entityType: entityType,
    entityId: entityId,
    operationType: type,
    payload: payload,
    status: status,
    attempts: 0,
    clientUpdatedAt: now,
    createdAt: now,
    updatedAt: now,
    syncedAt: syncedAt,
  );
}
