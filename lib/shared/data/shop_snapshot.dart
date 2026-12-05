import 'dart:convert';
import 'dart:math' as math;

import '../../features/stock/domain/stock_rules.dart';
import '../models/cached_entity.dart';
import '../models/shop_models.dart';
import '../models/sync_operation.dart';
import '../services/cache_pull_service.dart';

/// Vue locale de la boutique : lignes serveur du cache, auxquelles s'ajoute
/// la projection des opérations pas encore reflétées par le cache.
///
/// Règle anti-double application : une opération confirmée cesse d'être
/// projetée, effet par effet, dès qu'un rapatriement complet du type concerné
/// a commencé après sa confirmation (`passStartedAt` > `syncedAt`). Avant
/// cela, le cache ne contient pas encore son effet : la projection comble
/// l'écart. Les opérations rejetées, en conflit ou abandonnées ne sont jamais
/// projetées. Les quantités serveur ne sont jamais modifiées localement.
class ShopSnapshot {
  const ShopSnapshot({
    this.settings = const ShopSettings(),
    this.products = const {},
    this.variants = const {},
    this.balances = const {},
    this.movements = const [],
    this.sales = const {},
    this.saleReturns = const [],
    this.payments = const [],
    this.orders = const {},
    this.customers = const {},
    this.suppliers = const {},
    this.expenses = const {},
    this.categories = const {},
    this.units = const {},
    this.expenseCategories = const {},
    this.operations = const [],
    this.projectedOperationIds = const {},
    this.orderEvents = const {},
  });

  factory ShopSnapshot.build({
    required Map<String, List<CachedEntity>> cache,
    List<SyncOperation> operations = const [],
    Map<String, DateTime> passStartedAt = const {},
  }) => ShopSnapshot._fromPayloads(
    {
      for (final MapEntry(:key, :value) in cache.entries)
        key: value.map((entity) => entity.payload),
    },
    operations,
    passStartedAt,
  );

  /// Variante pour un isolat d'arrière-plan : les lignes arrivent en JSON brut
  /// (décodage hors du fil de l'interface), le résultat est identique à
  /// [ShopSnapshot.build].
  factory ShopSnapshot.fromRawPayloads({
    required Map<String, List<String>> raw,
    List<SyncOperation> operations = const [],
    Map<String, DateTime> passStartedAt = const {},
  }) => ShopSnapshot._fromPayloads(
    {
      for (final MapEntry(:key, :value) in raw.entries)
        key: value.map(
          (json) => Map<String, Object?>.from(jsonDecode(json) as Map),
        ),
    },
    operations,
    passStartedAt,
  );

  factory ShopSnapshot._fromPayloads(
    Map<String, Iterable<Map<String, Object?>>> payloads,
    List<SyncOperation> operations,
    Map<String, DateTime> passStartedAt,
  ) {
    final builder = _SnapshotBuilder.fromPayloads(payloads);
    final projected = <String>{};
    for (final operation in operations) {
      final coverage = _coverageFor(operation, passStartedAt);
      if (coverage == null) continue;
      if (builder.project(operation, coverage)) {
        projected.add(operation.operationId);
      }
    }
    return builder.toSnapshot(operations, projected);
  }

  static const empty = ShopSnapshot();

  final ShopSettings settings;

  ShopSnapshot copyWithSettings(ShopSettings settings) => ShopSnapshot(
    settings: settings,
    products: products,
    variants: variants,
    balances: balances,
    movements: movements,
    sales: sales,
    saleReturns: saleReturns,
    payments: payments,
    orders: orders,
    customers: customers,
    suppliers: suppliers,
    expenses: expenses,
    categories: categories,
    units: units,
    expenseCategories: expenseCategories,
    operations: operations,
    projectedOperationIds: projectedOperationIds,
    orderEvents: orderEvents,
  );
  final Map<String, Product> products;
  final Map<String, ProductVariant> variants;

  /// Soldes par variante.
  final Map<String, StockBalance> balances;

  /// Mouvements, du plus récent au plus ancien.
  final List<StockMovement> movements;
  final Map<String, Sale> sales;
  final List<SaleReturn> saleReturns;
  final List<Payment> payments;
  final Map<String, Order> orders;
  final Map<String, Customer> customers;
  final Map<String, Supplier> suppliers;
  final Map<String, Expense> expenses;
  final Map<String, ProductCategory> categories;

  /// Unités de mesure du commerçant (y compris supprimées, pour l'historique).
  final Map<String, ProductUnit> units;
  final Map<String, ExpenseCategory> expenseCategories;

  /// Catégories proposées (actives), triées par nom.
  List<ProductCategory> get activeCategories =>
      categories.values.where((c) => c.isActive).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Unités proposées (actives), triées par nom.
  List<ProductUnit> get activeUnits =>
      units.values.where((u) => u.isActive).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Unité d'un produit (`null` : aucune unité choisie).
  ProductUnit? unitOf(String productId) => units[products[productId]?.unitId];

  /// Toutes les opérations locales du propriétaire.
  final List<SyncOperation> operations;

  /// Opérations actuellement projetées dans cette vue.
  final Set<String> projectedOperationIds;

  /// Historique par commande, du plus ancien au plus récent.
  final Map<String, List<OrderEvent>> orderEvents;

  /// État d'envoi de la dernière photo choisie pour un produit.
  PhotoSyncStatus photoStatusOf(String productId) {
    final photos = operations.where(
      (o) => o.operationType == 'product.photo' && o.entityId == productId,
    );
    if (photos.isEmpty) return PhotoSyncStatus.none;
    return switch (photos.last.status) {
      SyncQueueStatus.pending ||
      SyncQueueStatus.processing => PhotoSyncStatus.pending,
      SyncQueueStatus.failed ||
      SyncQueueStatus.conflict => PhotoSyncStatus.failed,
      SyncQueueStatus.synced => PhotoSyncStatus.sent,
      SyncQueueStatus.discarded => PhotoSyncStatus.none,
    };
  }

  /// Index calculés une seule fois par vue (la vue est immuable). Évite de
  /// parcourir toutes les tailles / ventes / paiements pour chaque ligne.
  static final _indexes = Expando<_SnapshotIndexes>('indexes');

  _SnapshotIndexes get _index => _indexes[this] ??= _SnapshotIndexes(this);

  /// Tailles d'un produit, dans l'ordre d'affichage.
  List<ProductVariant> variantsOf(String productId) =>
      _index.variantsByProduct[productId] ?? const [];

  /// Ventes d'un client (tous statuts).
  List<Sale> salesOfCustomer(String customerId) =>
      _index.salesByCustomer[customerId] ?? const [];

  /// Commandes d'un client.
  List<Order> ordersOfCustomer(String customerId) =>
      _index.ordersByCustomer[customerId] ?? const [];

  /// Paiements rattachés à une vente.
  List<Payment> paymentsOfSale(String saleId) =>
      _index.paymentsBySale[saleId] ?? const [];

  /// Paiements rattachés à une commande.
  List<Payment> paymentsOfOrder(String orderId) =>
      _index.paymentsByOrder[orderId] ?? const [];

  num quantityOfVariant(String variantId) => balances[variantId]?.quantity ?? 0;

  /// Stock total = somme des tailles actives.
  num quantityOfProduct(String productId) => totalQuantity(
    variantsOf(
      productId,
    ).where((v) => v.isActive).map((v) => quantityOfVariant(v.id)),
  );

  /// Valeur au coût de valorisation (Σ quantité × CMP).
  num stockValueOfProduct(String productId) => variantsOf(productId)
      .where((v) => v.isActive)
      .map((v) {
        final balance = balances[v.id];
        return balance == null
            ? 0
            : StockPosition(
                quantity: balance.quantity,
                averageCost: balance.averageCost,
              ).valueAtCost;
      })
      .fold<num>(0, (sum, value) => sum + value);

  bool isLowStock(String productId) {
    final product = products[productId];
    if (product == null) return false;
    final sizes = variantsOf(productId).where((v) => v.isActive);
    return isProductLowStock(
      productMinimum: product.minimumStock,
      variants: [
        for (final size in sizes)
          (quantity: quantityOfVariant(size.id), minimum: size.minimumStock),
      ],
    );
  }

  num sellingPriceOf(ProductVariant variant) =>
      variant.sellingPrice ?? products[variant.productId]?.sellingPrice ?? 0;

  bool hasPendingStock(String productId) => variantsOf(
    productId,
  ).any((v) => balances[v.id]?.hasPendingChanges ?? false);

  int get waitingOperationCount => operations
      .where(
        (o) =>
            o.status == SyncQueueStatus.pending ||
            o.status == SyncQueueStatus.processing,
      )
      .length;

  List<SyncOperation> get problemOperations => operations
      .where(
        (o) =>
            o.status == SyncQueueStatus.failed ||
            o.status == SyncQueueStatus.conflict,
      )
      .toList(growable: false);

  /// Ventes en cours de remboursement par client (restes à payer).
  num receivablesOf(String customerId) => salesOfCustomer(customerId)
      .where((s) => s.isValidated)
      .fold<num>(0, (sum, sale) => sum + sale.balanceDue);

  /// Total des achats d'un client (ventes non annulées).
  num purchasesOf(String customerId) => salesOfCustomer(customerId)
      .where((s) => s.isValidated)
      .fold<num>(
        0,
        (sum, sale) => sum + sale.totalAmount - sale.returnedAmount,
      );
}

class _SnapshotIndexes {
  _SnapshotIndexes(ShopSnapshot snapshot) {
    for (final variant in snapshot.variants.values) {
      variantsByProduct.putIfAbsent(variant.productId, () => []).add(variant);
    }
    for (final list in variantsByProduct.values) {
      list.sort((a, b) {
        final order = a.sortOrder.compareTo(b.sortOrder);
        return order != 0 ? order : a.label.compareTo(b.label);
      });
    }
    for (final sale in snapshot.sales.values) {
      final customerId = sale.customerId;
      if (customerId != null) {
        salesByCustomer.putIfAbsent(customerId, () => []).add(sale);
      }
    }
    for (final order in snapshot.orders.values) {
      ordersByCustomer.putIfAbsent(order.customerId, () => []).add(order);
    }
    for (final payment in snapshot.payments) {
      final saleId = payment.saleId;
      final orderId = payment.orderId;
      if (saleId != null) {
        paymentsBySale.putIfAbsent(saleId, () => []).add(payment);
      }
      if (orderId != null) {
        paymentsByOrder.putIfAbsent(orderId, () => []).add(payment);
      }
    }
  }

  final variantsByProduct = <String, List<ProductVariant>>{};
  final salesByCustomer = <String, List<Sale>>{};
  final ordersByCustomer = <String, List<Order>>{};
  final paymentsBySale = <String, List<Payment>>{};
  final paymentsByOrder = <String, List<Payment>>{};
}

enum PhotoSyncStatus { none, pending, sent, failed }

/// Pour chaque type de cache, indique si l'effet de l'opération y figure
/// déjà. `null` : l'opération n'est pas projetée du tout.
typedef _Coverage = bool Function(CacheEntityKind kind);

typedef _When = bool Function(CacheEntityKind kind, void Function() effect);

_Coverage? _coverageFor(
  SyncOperation operation,
  Map<String, DateTime> passStartedAt,
) {
  switch (operation.status) {
    case SyncQueueStatus.pending || SyncQueueStatus.processing:
      return (_) => false;
    case SyncQueueStatus.synced:
      final syncedAt = operation.syncedAt;
      if (syncedAt == null) return (_) => false;
      bool covered(CacheEntityKind kind) {
        final pass = passStartedAt[kind.name];
        return pass != null && syncedAt.isBefore(pass);
      }

      if (CacheEntityKind.values.every(covered)) return null;
      return covered;
    case SyncQueueStatus.failed ||
        SyncQueueStatus.conflict ||
        SyncQueueStatus.discarded:
      return null;
  }
}

class _SnapshotBuilder {
  _SnapshotBuilder();

  factory _SnapshotBuilder.fromPayloads(
    Map<String, Iterable<Map<String, Object?>>> payloads,
  ) {
    final builder = _SnapshotBuilder();
    Iterable<Map<String, Object?>> rows(CacheEntityKind kind) =>
        payloads[kind.name] ?? const [];

    final settingsRows = rows(CacheEntityKind.businessSettings).toList();
    if (settingsRows.isNotEmpty) {
      builder.settings = ShopSettings.fromJson(settingsRows.first);
    }
    for (final row in rows(CacheEntityKind.productCategory)) {
      final category = ProductCategory.fromJson(row);
      builder.categories[category.id] = category;
    }
    for (final row in rows(CacheEntityKind.productUnit)) {
      final unit = ProductUnit.fromJson(row);
      builder.units[unit.id] = unit;
    }
    for (final row in rows(CacheEntityKind.product)) {
      final product = Product.fromJson(row);
      builder.products[product.id] = product;
    }
    for (final row in rows(CacheEntityKind.productVariant)) {
      final variant = ProductVariant.fromJson(row);
      builder.variants[variant.id] = variant;
    }
    for (final row in rows(CacheEntityKind.stockBalance)) {
      final balance = StockBalance.fromJson(row);
      builder.balances[balance.variantId] = balance;
    }
    for (final row in rows(CacheEntityKind.stockMovement)) {
      builder.movements.add(StockMovement.fromJson(row));
    }
    final saleItems = <String, List<SaleItem>>{};
    for (final row in rows(CacheEntityKind.saleItem)) {
      final item = SaleItem.fromJson(row);
      saleItems.putIfAbsent(item.saleId, () => []).add(item);
    }
    for (final row in rows(CacheEntityKind.sale)) {
      final id = row['id']! as String;
      builder.sales[id] = Sale.fromJson(row, saleItems[id] ?? const []);
    }
    final returnItems = <String, Map<String, num>>{};
    for (final row in rows(CacheEntityKind.saleReturnItem)) {
      final items = returnItems.putIfAbsent(
        row['sale_return_id']! as String,
        () => {},
      );
      final saleItemId = row['sale_item_id']! as String;
      items[saleItemId] = (items[saleItemId] ?? 0) + parseNum(row['quantity']);
    }
    for (final row in rows(CacheEntityKind.saleReturn)) {
      builder.saleReturns.add(
        SaleReturn.fromJson(row, returnItems[row['id']] ?? const {}),
      );
    }
    for (final row in rows(CacheEntityKind.payment)) {
      builder.payments.add(Payment.fromJson(row));
    }
    final orderItems = <String, List<OrderItem>>{};
    for (final row in rows(CacheEntityKind.orderItem)) {
      orderItems
          .putIfAbsent(row['order_id']! as String, () => [])
          .add(OrderItem.fromJson(row));
    }
    for (final row in rows(CacheEntityKind.order)) {
      final id = row['id']! as String;
      builder.orders[id] = Order.fromJson(row, orderItems[id] ?? const []);
    }
    for (final row in rows(CacheEntityKind.supplier)) {
      final supplier = Supplier.fromJson(row);
      builder.suppliers[supplier.id] = supplier;
    }
    for (final row in rows(CacheEntityKind.customer)) {
      final customer = Customer.fromJson(row);
      builder.customers[customer.id] = customer;
    }
    for (final row in rows(CacheEntityKind.expenseCategory)) {
      final category = ExpenseCategory.fromJson(row);
      builder.expenseCategories[category.id] = category;
    }
    for (final row in rows(CacheEntityKind.expense)) {
      final expense = Expense.fromJson(row);
      builder.expenses[expense.id] = expense;
    }
    for (final row in rows(CacheEntityKind.orderEvent)) {
      final event = OrderEvent.fromJson(row);
      builder.orderEvents.putIfAbsent(event.orderId, () => []).add(event);
    }
    return builder;
  }

  ShopSettings settings = const ShopSettings();
  final products = <String, Product>{};
  final variants = <String, ProductVariant>{};
  final balances = <String, StockBalance>{};
  final movements = <StockMovement>[];
  final sales = <String, Sale>{};
  final saleReturns = <SaleReturn>[];
  final payments = <Payment>[];
  final orders = <String, Order>{};
  final customers = <String, Customer>{};
  final suppliers = <String, Supplier>{};
  final expenses = <String, Expense>{};
  final categories = <String, ProductCategory>{};
  final units = <String, ProductUnit>{};
  final expenseCategories = <String, ExpenseCategory>{};
  final orderEvents = <String, List<OrderEvent>>{};

  ShopSnapshot toSnapshot(
    List<SyncOperation> operations,
    Set<String> projected,
  ) {
    movements.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    for (final events in orderEvents.values) {
      events.sort((a, b) => a.at.compareTo(b.at));
    }
    return ShopSnapshot(
      settings: settings,
      products: Map.unmodifiable(products),
      variants: Map.unmodifiable(variants),
      balances: Map.unmodifiable(balances),
      movements: List.unmodifiable(movements),
      sales: Map.unmodifiable(sales),
      saleReturns: List.unmodifiable(saleReturns),
      payments: List.unmodifiable(payments),
      orders: Map.unmodifiable(orders),
      customers: Map.unmodifiable(customers),
      suppliers: Map.unmodifiable(suppliers),
      expenses: Map.unmodifiable(expenses),
      categories: Map.unmodifiable(categories),
      units: Map.unmodifiable(units),
      expenseCategories: Map.unmodifiable(expenseCategories),
      operations: List.unmodifiable(operations),
      projectedOperationIds: Set.unmodifiable(projected),
      orderEvents: {
        for (final entry in orderEvents.entries)
          entry.key: List.unmodifiable(entry.value),
      },
    );
  }

  /// Applique l'effet affichable d'une opération. Retourne `true` si au moins
  /// un effet a été projeté.
  bool project(SyncOperation op, _Coverage covered) {
    final p = op.payload;
    final at = op.clientUpdatedAt.toLocal();
    var applied = false;
    bool when(CacheEntityKind kind, void Function() effect) {
      if (covered(kind)) return false;
      effect();
      applied = true;
      return true;
    }

    if (op.operationType.startsWith('order.')) {
      final action = switch (op.operationType) {
        'order.upsert' =>
          orders.containsKey(op.entityId) ? 'order.updated' : 'order.created',
        'order.set_status' => 'order.status',
        'order.deliver' => 'order.delivered',
        'order.cancel' => 'order.cancelled',
        _ => null,
      };
      // Une commande close n'accepte plus d'opération : aucun événement
      // fictif (ex. seconde livraison) n'est ajouté à l'historique.
      final target = orders[op.entityId];
      final accepted = op.operationType == 'order.upsert'
          ? target == null || target.isOpen
          : target != null && target.isOpen;
      if (action != null && accepted) {
        when(CacheEntityKind.orderEvent, () {
          orderEvents
              .putIfAbsent(op.entityId, () => [])
              .add(
                OrderEvent(
                  orderId: op.entityId,
                  action: action,
                  at: at,
                  status: parseString(p['status']),
                  refundAmount: parseNumOrNull(p['refund_amount']),
                  syncState: SyncState.pending,
                ),
              );
        });
      }
    }

    switch (op.operationType) {
      case 'settings.update':
        when(CacheEntityKind.businessSettings, () {
          settings = settings.merge(p);
        });
      case 'product.photo':
        when(CacheEntityKind.product, () {
          final product = products[op.entityId];
          if (product == null) return;
          final local = parseString(p['local_path']);
          products[op.entityId] =
              op.status == SyncQueueStatus.synced || local == null
              ? product.merge({'image_path': p['storage_path']})
              : product.withLocalImage(local);
        });
      case 'category.upsert':
        when(CacheEntityKind.productCategory, () {
          final existing = categories[op.entityId];
          categories[op.entityId] =
              (existing ?? ProductCategory(id: op.entityId, name: '')).merge(p);
        });
      case 'unit.upsert':
        when(CacheEntityKind.productUnit, () {
          final existing = units[op.entityId];
          units[op.entityId] =
              (existing ??
                      ProductUnit(id: op.entityId, name: '', abbreviation: ''))
                  .merge(p);
        });
      case 'product.upsert':
        _projectProduct(op, p, when);
      case 'product.create':
        // Produit, tailles puis stock initial : même logique que
        // `product.upsert` suivie de mouvements « opening_balance ».
        _projectProduct(op, p, when);
        final date = parseDate(p['occurred_at']) ?? at;
        for (final (index, line) in _list(p['initial_stock']).indexed) {
          final variant = _resolveVariant(line);
          if (variant == null) continue;
          _projectManualMovement(
            op,
            index,
            variant,
            'opening_balance',
            parseNum(line['quantity']),
            parseNumOrNull(line['unit_cost']),
            date,
            parseString(line['notes']),
            when,
          );
        }
      case 'customer.upsert':
        when(CacheEntityKind.customer, () {
          final existing = customers[op.entityId];
          customers[op.entityId] = Customer(
            id: op.entityId,
            name: parseString(p['name']) ?? existing?.name ?? '',
            phone: p.containsKey('phone')
                ? parseString(p['phone'])
                : existing?.phone,
            notes: p.containsKey('notes')
                ? parseString(p['notes'])
                : existing?.notes,
            isActive: parseBool(p['is_active'], existing?.isActive ?? true),
            syncState: SyncState.pending,
          );
        });
      case 'expense.record':
        when(CacheEntityKind.expense, () {
          expenses[op.entityId] = Expense(
            id: op.entityId,
            label: parseString(p['label']) ?? '',
            amount: parseNum(p['amount']),
            date: parseCalendarDate(p['expense_date']) ?? at,
            categoryId:
                parseString(p['category_id']) ?? _otherExpenseCategory(),
            paymentMethod: parseString(p['payment_method']) ?? 'cash',
            syncState: SyncState.pending,
          );
        });
      case 'expense.cancel':
        when(CacheEntityKind.expense, () {
          final expense = expenses[op.entityId];
          if (expense != null) expenses[op.entityId] = expense.cancelled();
        });
      case 'stock.entry' || 'purchase.receive':
        final date = parseDate(p['purchase_date']) ?? at;
        var total = 0.0;
        for (final (index, item) in _list(p['items']).indexed) {
          final variant = _resolveVariant(item);
          if (variant == null) continue;
          final quantity = parseNum(item['quantity']);
          final cost =
              parseNumOrNull(item['unit_cost']) ??
              variant.purchasePrice ??
              products[variant.productId]?.purchasePrice ??
              0;
          total += quantity * cost;
          when(CacheEntityKind.stockBalance, () {
            _changeStock(
              variant,
              (position) => position.receive(quantity, cost),
            );
          });
          when(CacheEntityKind.stockMovement, () {
            _addMovement(
              op,
              index,
              variant,
              'purchase_receipt',
              quantity,
              cost,
              date,
              parseString(p['notes']),
            );
          });
        }
        final paid = parseNum(p['paid_amount']);
        if (paid > 0) {
          when(CacheEntityKind.payment, () {
            payments.add(
              Payment(
                id: '${op.operationId}:payment',
                amount: math.min(paid, total),
                paidAt: date,
                purchaseId: op.entityId,
                method: parseString(p['payment_method']) ?? 'cash',
                syncState: SyncState.pending,
              ),
            );
          });
        }
      case 'stock.adjust':
        final variant = _resolveVariant(
          op.entityType == 'product'
              ? {'product_id': op.entityId}
              : {'variant_id': op.entityId},
        );
        if (variant == null) break;
        _projectManualMovement(
          op,
          0,
          variant,
          '${p['movement_type']}',
          parseNum(p['quantity']),
          parseNumOrNull(p['unit_cost']),
          parseDate(p['occurred_at']) ?? at,
          parseString(p['notes']),
          when,
        );
      case 'inventory.validate':
        final date = parseDate(p['counted_at']) ?? at;
        for (final (index, item) in _list(p['items']).indexed) {
          final variant = _resolveVariant(item);
          if (variant == null) continue;
          final counted = parseNum(item['counted_quantity']);
          final difference = counted - quantityOfVariant(variant.id);
          if (difference == 0) continue;
          final cost = balances[variant.id]?.averageCost ?? 0;
          when(CacheEntityKind.stockBalance, () {
            _changeStock(
              variant,
              (position) => StockPosition(
                quantity: counted,
                averageCost: position.averageCost,
              ),
            );
          });
          when(CacheEntityKind.stockMovement, () {
            _addMovement(
              op,
              index,
              variant,
              difference > 0 ? 'positive_adjustment' : 'negative_adjustment',
              difference.abs(),
              cost,
              date,
              parseString(item['notes']) ?? 'Pointage',
            );
          });
        }
      case 'sale.post':
        _projectSale(
          op: op,
          saleId: op.entityId,
          customerId: parseString(p['customer_id']),
          orderId: null,
          saleDate: parseDate(p['sale_date']) ?? at,
          dueDate: parseCalendarDate(p['due_date']),
          discount: parseNum(p['discount_amount']),
          items: _list(p['items']),
          priorPaid: 0,
          payments: _list(p['payments']),
          when: when,
        );
      case 'sale.cancel':
        final sale = sales[op.entityId];
        if (sale == null || sale.isCancelled) break;
        final date = parseDate(p['cancelled_at']) ?? at;
        final returned = _returnedQuantities(sale.id);
        for (final (index, item) in sale.items.indexed) {
          final remaining = item.quantity - (returned[item.id] ?? 0);
          final variant = variants[item.variantId];
          if (remaining <= 0 || variant == null) continue;
          when(CacheEntityKind.stockBalance, () {
            _changeStock(
              variant,
              (position) => position.receive(remaining, item.unitCost),
            );
          });
          when(CacheEntityKind.stockMovement, () {
            _addMovement(
              op,
              index,
              variant,
              'sale_cancellation',
              remaining,
              item.unitCost,
              date,
              parseString(p['reason']),
            );
          });
        }
        if (sale.paidAmount > 0) {
          when(CacheEntityKind.payment, () {
            payments.add(
              Payment(
                id: '${op.operationId}:refund',
                amount: sale.paidAmount,
                paidAt: date,
                saleId: sale.id,
                paymentType: 'refund',
                method: parseString(p['refund_method']) ?? 'cash',
                syncState: SyncState.pending,
              ),
            );
          });
        }
        when(CacheEntityKind.sale, () {
          sales[sale.id] = sale.copyWith(
            status: 'cancelled',
            balanceDue: 0,
            paidAmount: 0,
          );
        });
      case 'sale.return':
        final sale = sales[parseString(p['sale_id'])];
        if (sale == null || !sale.isValidated) break;
        final restock = parseBool(p['restock'], true);
        final date = parseDate(p['returned_at']) ?? at;
        var returnTotal = 0;
        final quantities = <String, num>{};
        for (final (index, raw) in _list(p['items']).indexed) {
          final item = sale.items
              .where((i) => i.id == parseString(raw['sale_item_id']))
              .firstOrNull;
          if (item == null || item.quantity == 0) continue;
          final quantity = parseNum(raw['quantity']);
          quantities[item.id] = (quantities[item.id] ?? 0) + quantity;
          if (sale.subtotal > 0) {
            returnTotal +=
                (item.lineTotal *
                        quantity /
                        item.quantity *
                        sale.totalAmount /
                        sale.subtotal)
                    .round();
          }
          final variant = variants[item.variantId];
          if (restock && variant != null) {
            when(CacheEntityKind.stockBalance, () {
              _changeStock(
                variant,
                (position) => position.receive(quantity, item.unitCost),
              );
            });
            when(CacheEntityKind.stockMovement, () {
              _addMovement(
                op,
                index,
                variant,
                'customer_return',
                quantity,
                item.unitCost,
                date,
                parseString(p['reason']),
              );
            });
          }
        }
        when(CacheEntityKind.saleReturn, () {
          saleReturns.add(
            SaleReturn(
              id: op.entityId,
              saleId: sale.id,
              status: 'validated',
              restock: restock,
              totalAmount: returnTotal,
              validatedAt: date,
              items: quantities,
            ),
          );
        });
        final refund = parseNum(p['refund_amount']);
        if (refund > 0) {
          when(CacheEntityKind.payment, () {
            payments.add(
              Payment(
                id: '${op.operationId}:refund',
                amount: refund,
                paidAt: date,
                saleId: sale.id,
                paymentType: 'refund',
                syncState: SyncState.pending,
              ),
            );
          });
        }
        when(CacheEntityKind.sale, () {
          final paid = sale.paidAmount - refund;
          final returnedAmount = sale.returnedAmount + returnTotal;
          sales[sale.id] = sale.copyWith(
            returnedAmount: returnedAmount,
            paidAmount: paid,
            balanceDue: math.max(0, sale.totalAmount - returnedAmount - paid),
            status: _saleStatus(sale.totalAmount - returnedAmount, paid),
          );
        });
      case 'payment.record':
        final type = '${p['document_type']}';
        final documentId = parseString(p['document_id']);
        final amount = parseNum(p['amount']);
        final date = parseDate(p['paid_at']) ?? at;
        final order = type == 'order' ? orders[documentId] : null;
        when(CacheEntityKind.payment, () {
          payments.add(
            Payment(
              id: op.entityId,
              amount: amount,
              paidAt: date,
              saleId: type == 'sale' ? documentId : order?.saleId,
              orderId: order?.id,
              purchaseId: type == 'purchase' ? documentId : null,
              method: parseString(p['method']) ?? 'cash',
              syncState: SyncState.pending,
            ),
          );
        });
        if (type == 'sale') {
          when(CacheEntityKind.sale, () => _addSalePayment(documentId, amount));
        } else if (order != null) {
          when(CacheEntityKind.order, () {
            final paid = order.paidAmount + amount;
            orders[order.id] = order.copyWith(
              paidAmount: paid,
              balanceDue: math.max(0, order.totalAmount - paid),
            );
          });
        }
      case 'customer.payment':
        var remaining = parseNum(p['amount']);
        final date = parseDate(p['paid_at']) ?? at;
        final open =
            sales.values
                .where(
                  (s) =>
                      s.customerId == op.entityId &&
                      const {
                        'validated',
                        'partially_paid',
                      }.contains(s.status) &&
                      s.balanceDue > 0,
                )
                .toList()
              ..sort((a, b) => a.saleDate.compareTo(b.saleDate));
        for (final (index, sale) in open.indexed) {
          if (remaining <= 0) break;
          final part = math.min(remaining, sale.balanceDue);
          remaining -= part;
          when(CacheEntityKind.payment, () {
            payments.add(
              Payment(
                id: '${op.operationId}:$index',
                amount: part,
                paidAt: date,
                saleId: sale.id,
                orderId: sale.orderId,
                method: parseString(p['method']) ?? 'cash',
                syncState: SyncState.pending,
              ),
            );
          });
          when(CacheEntityKind.sale, () => _addSalePayment(sale.id, part));
        }
      case 'order.upsert':
        when(CacheEntityKind.order, () {
          final existing = orders[op.entityId];
          final rawItems = _list(p['items']);
          final items = rawItems.isEmpty && existing != null
              ? existing.items
              : [
                  for (final raw in rawItems)
                    if (_resolveVariant(raw) case final variant?)
                      OrderItem(
                        productId: variant.productId,
                        variantId: variant.id,
                        quantity: parseNum(raw['quantity']),
                        unitPrice:
                            parseNumOrNull(raw['unit_price']) ??
                            sellingPrice(variant),
                        productName: products[variant.productId]?.name,
                        variantLabel: variant.label,
                      ),
                ];
          final subtotal = items.fold<num>(
            0,
            (sum, i) => sum + _round2(i.quantity * i.unitPrice),
          );
          final discount =
              parseNumOrNull(p['discount_amount']) ??
              existing?.discountAmount ??
              0;
          final total = (subtotal - discount).round();
          final advance = existing == null && p['advance'] is Map
              ? parseNum((p['advance']! as Map)['amount'])
              : 0;
          final paid = (existing?.paidAmount ?? 0) + advance;
          orders[op.entityId] = Order(
            id: op.entityId,
            customerId:
                parseString(p['customer_id']) ?? existing?.customerId ?? '',
            status: existing?.status ?? parseString(p['status']) ?? 'pending',
            totalAmount: total,
            documentNumber: existing?.documentNumber,
            orderDate: existing?.orderDate ?? at,
            dueDate: p.containsKey('due_date')
                ? parseCalendarDate(p['due_date'])
                : existing?.dueDate,
            discountAmount: discount,
            paidAmount: paid,
            balanceDue: math.max(0, total - paid),
            items: items,
            syncState: SyncState.pending,
          );
          if (advance > 0) {
            when(CacheEntityKind.payment, () {
              payments.add(
                Payment(
                  id: '${op.operationId}:advance',
                  amount: advance,
                  paidAt: at,
                  orderId: op.entityId,
                  method:
                      parseString((p['advance']! as Map)['method']) ?? 'cash',
                  syncState: SyncState.pending,
                ),
              );
            });
          }
        });
      case 'order.set_status':
        when(CacheEntityKind.order, () {
          final order = orders[op.entityId];
          if (order != null && order.isOpen) {
            orders[order.id] = order.copyWith(status: parseString(p['status']));
          }
        });
      case 'order.cancel':
        final order = orders[op.entityId];
        if (order == null || !order.isOpen) break;
        final refund = parseNumOrNull(p['refund_amount']) ?? order.paidAmount;
        if (refund > 0) {
          when(CacheEntityKind.payment, () {
            payments.add(
              Payment(
                id: '${op.operationId}:refund',
                amount: refund,
                paidAt: parseDate(p['cancelled_at']) ?? at,
                orderId: order.id,
                paymentType: 'refund',
                syncState: SyncState.pending,
              ),
            );
          });
        }
        when(CacheEntityKind.order, () {
          orders[order.id] = order.copyWith(
            status: 'cancelled',
            balanceDue: 0,
            paidAmount: order.paidAmount - refund,
          );
        });
      case 'order.deliver':
        final order = orders[op.entityId];
        if (order == null || !order.isOpen) break;
        final saleId = parseString(p['sale_id']) ?? '${op.operationId}:sale';
        _projectSale(
          op: op,
          saleId: saleId,
          customerId: order.customerId,
          orderId: order.id,
          saleDate: parseDate(p['delivered_at']) ?? at,
          dueDate: parseCalendarDate(p['due_date']),
          discount: order.discountAmount,
          items: [
            for (final item in order.items)
              {
                'variant_id': item.variantId,
                'quantity': item.quantity,
                'unit_price': item.unitPrice,
              },
          ],
          priorPaid: order.paidAmount,
          payments: _list(p['payments']),
          when: when,
        );
        when(CacheEntityKind.order, () {
          final extra = _list(
            p['payments'],
          ).fold<num>(0, (sum, payment) => sum + parseNum(payment['amount']));
          orders[order.id] = order.copyWith(
            status: 'delivered',
            saleId: saleId,
            paidAmount: order.paidAmount + extra,
            balanceDue: math.max(
              0,
              order.totalAmount - order.paidAmount - extra,
            ),
          );
        });
    }
    return applied;
  }

  void _projectSale({
    required SyncOperation op,
    required String saleId,
    required String? customerId,
    required String? orderId,
    required DateTime saleDate,
    required DateTime? dueDate,
    required num discount,
    required List<Map<String, Object?>> items,
    required num priorPaid,
    required List<Map<String, Object?>> payments,
    required bool Function(CacheEntityKind, void Function()) when,
  }) {
    final lines = <SaleItem>[];
    for (final (index, raw) in items.indexed) {
      final variant = _resolveVariant(raw);
      if (variant == null) continue;
      final quantity = parseNum(raw['quantity']);
      final price = parseNumOrNull(raw['unit_price']) ?? sellingPrice(variant);
      final cost = balances[variant.id]?.averageCost ?? 0;
      final itemId = parseString(raw['id']) ?? '${op.operationId}:$index';
      lines.add(
        SaleItem(
          id: itemId,
          saleId: saleId,
          productId: variant.productId,
          variantId: variant.id,
          quantity: quantity,
          unitPrice: price,
          unitCost: cost,
          lineTotal: _round2(quantity * price),
          productName: products[variant.productId]?.name,
          variantLabel: variant.label,
        ),
      );
      when(CacheEntityKind.stockBalance, () {
        _changeStock(
          variant,
          (position) => position.issue(quantity, allowNegative: true),
        );
      });
      when(CacheEntityKind.stockMovement, () {
        _addMovement(
          op,
          index,
          variant,
          'sale',
          quantity,
          cost,
          saleDate,
          null,
        );
      });
    }
    var paidNow = 0.0;
    for (final (index, raw) in payments.indexed) {
      final amount = parseNum(raw['amount']);
      paidNow += amount;
      when(CacheEntityKind.payment, () {
        this.payments.add(
          Payment(
            id: parseString(raw['id']) ?? '${op.operationId}:payment:$index',
            amount: amount,
            paidAt: parseDate(raw['paid_at']) ?? saleDate,
            saleId: saleId,
            orderId: orderId,
            method: parseString(raw['method']) ?? 'cash',
            syncState: SyncState.pending,
          ),
        );
      });
    }
    when(CacheEntityKind.sale, () {
      final subtotal = lines.fold<num>(0, (sum, line) => sum + line.lineTotal);
      final total = (subtotal - discount).round();
      final paid = priorPaid + paidNow;
      sales[saleId] = Sale(
        id: saleId,
        status: _saleStatus(total, paid),
        saleDate: saleDate,
        totalAmount: total,
        customerId: customerId,
        orderId: orderId,
        subtotal: subtotal,
        discountAmount: discount,
        paidAmount: paid,
        balanceDue: math.max(0, total - paid),
        dueDate: dueDate,
        items: lines,
        syncState: SyncState.pending,
      );
    });
  }

  void _addSalePayment(String? saleId, num amount) {
    final sale = sales[saleId];
    if (sale == null) return;
    final paid = sale.paidAmount + amount;
    final due = sale.totalAmount - sale.returnedAmount;
    sales[sale.id] = sale.copyWith(
      paidAmount: paid,
      balanceDue: math.max(0, due - paid),
      status: _saleStatus(due, paid),
    );
  }

  static String _saleStatus(num total, num paid) => paid >= total
      ? 'paid'
      : paid <= 0
      ? 'validated'
      : 'partially_paid';

  Map<String, num> _returnedQuantities(String saleId) {
    final result = <String, num>{};
    for (final saleReturn in saleReturns) {
      if (saleReturn.saleId != saleId || saleReturn.status != 'validated') {
        continue;
      }
      saleReturn.items.forEach((itemId, quantity) {
        result[itemId] = (result[itemId] ?? 0) + quantity;
      });
    }
    return result;
  }

  num quantityOfVariant(String variantId) => balances[variantId]?.quantity ?? 0;

  num sellingPrice(ProductVariant variant) =>
      variant.sellingPrice ?? products[variant.productId]?.sellingPrice ?? 0;

  ProductVariant? _resolveVariant(Map<String, Object?> item) {
    final variantId = parseString(item['variant_id']);
    if (variantId != null) return variants[variantId];
    final productId = parseString(item['product_id']);
    if (productId == null) return null;
    final candidates = variants.values.where((v) => v.productId == productId);
    return candidates.where((v) => v.isDefault).firstOrNull ??
        (candidates.where((v) => v.isActive).length == 1
            ? candidates.firstWhere((v) => v.isActive)
            : null);
  }

  void _changeStock(
    ProductVariant variant,
    StockPosition Function(StockPosition position) change,
  ) {
    final current =
        balances[variant.id] ??
        StockBalance(
          variantId: variant.id,
          productId: variant.productId,
          quantity: 0,
          averageCost: 0,
        );
    final next = change(
      StockPosition(
        quantity: current.quantity,
        averageCost: current.averageCost,
      ),
    );
    balances[variant.id] = current.copyWith(
      quantity: next.quantity,
      averageCost: next.averageCost,
    );
  }

  void _projectProduct(SyncOperation op, Map<String, Object?> p, _When when) {
    when(CacheEntityKind.product, () {
      final existing = products[op.entityId];
      products[op.entityId] = (existing ?? Product(id: op.entityId, name: ''))
          .merge(p);
    });
    for (final raw in _list(p['variants'])) {
      final id = parseString(raw['id']);
      if (id == null) continue;
      when(CacheEntityKind.productVariant, () {
        final existing = variants[id];
        variants[id] = ProductVariant(
          id: id,
          productId: op.entityId,
          label: parseString(raw['label']) ?? existing?.label ?? 'Standard',
          isDefault: parseBool(raw['is_default'], existing?.isDefault ?? false),
          sku: raw.containsKey('sku') ? parseString(raw['sku']) : existing?.sku,
          sellingPrice: raw.containsKey('selling_price')
              ? parseNumOrNull(raw['selling_price'])
              : existing?.sellingPrice,
          purchasePrice: raw.containsKey('purchase_price')
              ? parseNumOrNull(raw['purchase_price'])
              : existing?.purchasePrice,
          minimumStock: raw.containsKey('minimum_stock')
              ? parseNumOrNull(raw['minimum_stock'])
              : existing?.minimumStock,
          sortOrder: parseNum(
            raw['sort_order'],
            existing?.sortOrder ?? 0,
          ).toInt(),
          isActive: parseBool(raw['is_active'], existing?.isActive ?? true),
          syncState: SyncState.pending,
        );
      });
      balances.putIfAbsent(
        id,
        () => StockBalance(
          variantId: id,
          productId: op.entityId,
          quantity: 0,
          averageCost: 0,
        ),
      );
    }
  }

  /// Mouvement manuel (stock initial, ajustement, perte…) : coût retenu
  /// identique au serveur (`post_stock_movement`).
  void _projectManualMovement(
    SyncOperation op,
    int index,
    ProductVariant variant,
    String type,
    num quantity,
    num? unitCost,
    DateTime date,
    String? notes,
    _When when,
  ) {
    final current = balances[variant.id];
    final averageCost = current?.averageCost ?? 0;
    final fallbackCost =
        variant.purchasePrice ??
        products[variant.productId]?.purchasePrice ??
        0;
    final num cost = switch (type) {
      'opening_balance' => unitCost ?? fallbackCost,
      'customer_return' =>
        unitCost ?? (averageCost > 0 ? averageCost : fallbackCost),
      'positive_adjustment' => averageCost > 0 ? averageCost : fallbackCost,
      _ => averageCost,
    };
    final incoming = const {
      'opening_balance',
      'customer_return',
      'positive_adjustment',
    }.contains(type);
    when(CacheEntityKind.stockBalance, () {
      _changeStock(
        variant,
        (position) => incoming
            ? position.receive(quantity, cost)
            : position.issue(quantity, allowNegative: true),
      );
    });
    when(CacheEntityKind.stockMovement, () {
      _addMovement(op, index, variant, type, quantity, cost, date, notes);
    });
  }

  void _addMovement(
    SyncOperation op,
    int index,
    ProductVariant variant,
    String type,
    num quantity,
    num unitCost,
    DateTime occurredAt,
    String? notes,
  ) {
    movements.add(
      StockMovement(
        id: '${op.operationId}:$index',
        productId: variant.productId,
        variantId: variant.id,
        type: type,
        quantity: quantity,
        unitCost: unitCost,
        occurredAt: occurredAt,
        notes: notes,
        syncState: SyncState.pending,
      ),
    );
  }

  String? _otherExpenseCategory() => expenseCategories.values
      .where((c) => c.name.toLowerCase() == 'autres')
      .firstOrNull
      ?.id;

  static List<Map<String, Object?>> _list(Object? value) => value is List
      ? [
          for (final item in value)
            if (item is Map) Map<String, Object?>.from(item),
        ]
      : const [];

  static num _round2(num value) => (value * 100).round() / 100;
}
