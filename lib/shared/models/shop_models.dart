/// Modèles de lecture construits depuis les lignes serveur du cache local
/// (`entity_cache`) ou projetés depuis les opérations en attente.
library;

/// Origine d'une donnée affichée.
enum SyncState {
  /// Confirmée par le serveur.
  confirmed,

  /// Issue d'une opération locale pas encore confirmée.
  pending,
}

num parseNum(Object? value, [num fallback = 0]) {
  if (value is num) return value;
  if (value is String) return num.tryParse(value) ?? fallback;
  return fallback;
}

num? parseNumOrNull(Object? value) {
  if (value is num) return value;
  if (value is String) return num.tryParse(value);
  return null;
}

DateTime? parseDate(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;

String? parseString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

bool parseBool(Object? value, [bool fallback = false]) =>
    value is bool ? value : fallback;

class ShopSettings {
  const ShopSettings({
    this.businessName,
    this.phone,
    this.contactEmail,
    this.address,
    this.locality,
    this.logoUrl,
    this.currencyCode = 'XOF',
    this.allowNegativeStock = false,
    this.paymentReminderDays = 7,
    this.syncState = SyncState.confirmed,
  });

  factory ShopSettings.fromJson(Map<String, Object?> json) => ShopSettings(
    businessName: parseString(json['business_name']),
    phone: parseString(json['phone']),
    contactEmail: parseString(json['contact_email']),
    address: parseString(json['address']),
    locality: parseString(json['locality']),
    logoUrl: parseString(json['logo_url']),
    currencyCode: parseString(json['currency_code']) ?? 'XOF',
    allowNegativeStock: parseBool(json['allow_negative_stock']),
    paymentReminderDays: parseNum(json['payment_reminder_days'], 7).toInt(),
  );

  final String? businessName;
  final String? phone;
  final String? contactEmail;
  final String? address;
  final String? locality;
  final String? logoUrl;
  final String currencyCode;
  final bool allowNegativeStock;
  final int paymentReminderDays;
  final SyncState syncState;

  /// Fusionne un payload `settings.update` (clés absentes = inchangées).
  ShopSettings merge(Map<String, Object?> payload) {
    String? text(String key, String? current) =>
        payload.containsKey(key) ? parseString(payload[key]) : current;
    return ShopSettings(
      businessName: text('business_name', businessName),
      phone: text('phone', phone),
      contactEmail: text('contact_email', contactEmail),
      address: text('address', address),
      locality: text('locality', locality),
      logoUrl: text('logo_url', logoUrl),
      currencyCode: currencyCode,
      allowNegativeStock: payload['allow_negative_stock'] is bool
          ? payload['allow_negative_stock']! as bool
          : allowNegativeStock,
      paymentReminderDays:
          parseNumOrNull(payload['payment_reminder_days'])?.toInt() ??
          paymentReminderDays,
      syncState: SyncState.pending,
    );
  }
}

/// Catégorie libre, propre à chaque commerçant (aucune n'est imposée).
class ProductCategory {
  const ProductCategory({
    required this.id,
    required this.name,
    this.isActive = true,
    this.syncState = SyncState.confirmed,
  });

  factory ProductCategory.fromJson(Map<String, Object?> json) =>
      ProductCategory(
        id: json['id']! as String,
        name: '${json['name']}',
        isActive: parseBool(json['is_active'], true),
      );

  final String id;
  final String name;

  /// `false` : supprimée (masquée), conservée pour l'historique.
  final bool isActive;
  final SyncState syncState;

  ProductCategory merge(Map<String, Object?> payload) => ProductCategory(
    id: id,
    name: parseString(payload['name']) ?? name,
    isActive: payload['is_active'] is bool
        ? payload['is_active']! as bool
        : isActive,
    syncState: SyncState.pending,
  );
}

/// Unité de mesure du commerçant (pièce, carton, kg, litre, mètre…).
/// `decimalPlaces` : précision des quantités (0 = entiers, jusqu'à 3).
class ProductUnit {
  const ProductUnit({
    required this.id,
    required this.name,
    required this.abbreviation,
    this.decimalPlaces = 0,
    this.isActive = true,
    this.syncState = SyncState.confirmed,
  });

  factory ProductUnit.fromJson(Map<String, Object?> json) => ProductUnit(
    id: json['id']! as String,
    name: '${json['name']}',
    abbreviation: parseString(json['abbreviation']) ?? '${json['name']}',
    decimalPlaces: parseNum(json['decimal_places']).toInt(),
    isActive: parseBool(json['is_active'], true),
  );

  final String id;
  final String name;
  final String abbreviation;
  final int decimalPlaces;
  final bool isActive;
  final SyncState syncState;

  ProductUnit merge(Map<String, Object?> payload) => ProductUnit(
    id: id,
    name: parseString(payload['name']) ?? name,
    abbreviation: parseString(payload['abbreviation']) ?? abbreviation,
    decimalPlaces:
        parseNumOrNull(payload['decimal_places'])?.toInt() ?? decimalPlaces,
    isActive: payload['is_active'] is bool
        ? payload['is_active']! as bool
        : isActive,
    syncState: SyncState.pending,
  );
}

/// Caractéristique facultative « libellé : valeur » (garantie, modèle,
/// contenance, numéro de lot…). Aucune n'est imposée.
class ProductAttribute {
  const ProductAttribute(this.label, this.value);

  final String label;
  final String value;

  Map<String, Object?> toJson() => {'label': label, 'value': value};

  static List<ProductAttribute> listFrom(Object? raw) => [
    if (raw is List)
      for (final item in raw)
        if (item is Map &&
            parseString(item['label']) != null &&
            parseString(item['value']) != null)
          ProductAttribute(
            parseString(item['label'])!,
            parseString(item['value'])!,
          ),
  ];
}

class Product {
  const Product({
    required this.id,
    required this.name,
    this.sku,
    this.barcode,
    this.categoryId,
    this.description,
    this.imagePath,
    this.purchasePrice = 0,
    this.sellingPrice = 0,
    this.minimumStock = 0,
    this.isActive = true,
    this.syncState = SyncState.confirmed,
    this.localImagePath,
    this.createdAt,
    this.unitId,
    this.brand,
    this.attributes = const [],
  });

  factory Product.fromJson(Map<String, Object?> json) => Product(
    id: json['id']! as String,
    name: '${json['name']}',
    sku: parseString(json['sku']),
    barcode: parseString(json['barcode']),
    categoryId: parseString(json['category_id']),
    description: parseString(json['description']),
    imagePath: parseString(json['image_path']),
    purchasePrice: parseNum(json['purchase_price']),
    sellingPrice: parseNum(json['selling_price']),
    minimumStock: parseNum(json['minimum_stock']),
    isActive: parseBool(json['is_active'], true) && json['deleted_at'] == null,
    createdAt: parseDate(json['created_at']),
    unitId: parseString(json['unit_id']),
    brand: parseString(json['brand']),
    attributes: ProductAttribute.listFrom(json['attributes']),
  );

  final String id;
  final String name;
  final String? sku;
  final String? barcode;
  final String? categoryId;
  final String? description;
  final String? imagePath;
  final num purchasePrice;
  final num sellingPrice;
  final num minimumStock;
  final bool isActive;
  final SyncState syncState;

  /// Photo choisie sur la tablette, pas encore confirmée par le serveur.
  final String? localImagePath;

  /// Création côté serveur ; nulle pour un produit pas encore confirmé.
  final DateTime? createdAt;

  /// Unité de mesure (facultative : sans unité, quantités « à la pièce »).
  final String? unitId;

  /// Marque ou fabricant (facultatif).
  final String? brand;

  /// Caractéristiques complémentaires facultatives.
  final List<ProductAttribute> attributes;

  Product withLocalImage(String path) => Product(
    id: id,
    name: name,
    sku: sku,
    barcode: barcode,
    categoryId: categoryId,
    description: description,
    imagePath: imagePath,
    purchasePrice: purchasePrice,
    sellingPrice: sellingPrice,
    minimumStock: minimumStock,
    isActive: isActive,
    syncState: SyncState.pending,
    localImagePath: path,
    createdAt: createdAt,
    unitId: unitId,
    brand: brand,
    attributes: attributes,
  );

  /// Fusionne un payload `product.upsert` (clés absentes = inchangées).
  Product merge(Map<String, Object?> payload) => Product(
    id: id,
    name: parseString(payload['name']) ?? name,
    sku: payload.containsKey('sku') ? parseString(payload['sku']) : sku,
    barcode: payload.containsKey('barcode')
        ? parseString(payload['barcode'])
        : barcode,
    categoryId: payload.containsKey('category_id')
        ? parseString(payload['category_id'])
        : categoryId,
    description: payload.containsKey('description')
        ? parseString(payload['description'])
        : description,
    imagePath: payload.containsKey('image_path')
        ? parseString(payload['image_path'])
        : imagePath,
    purchasePrice: parseNumOrNull(payload['purchase_price']) ?? purchasePrice,
    sellingPrice: parseNumOrNull(payload['selling_price']) ?? sellingPrice,
    minimumStock: parseNumOrNull(payload['minimum_stock']) ?? minimumStock,
    isActive: payload['is_active'] is bool
        ? payload['is_active']! as bool
        : isActive,
    syncState: SyncState.pending,
    localImagePath: localImagePath,
    createdAt: createdAt,
    unitId: payload.containsKey('unit_id')
        ? parseString(payload['unit_id'])
        : unitId,
    brand: payload.containsKey('brand') ? parseString(payload['brand']) : brand,
    attributes: payload.containsKey('attributes')
        ? ProductAttribute.listFrom(payload['attributes'])
        : attributes,
  );
}

class ProductVariant {
  const ProductVariant({
    required this.id,
    required this.productId,
    required this.label,
    this.isDefault = false,
    this.sku,
    this.sellingPrice,
    this.purchasePrice,
    this.minimumStock,
    this.sortOrder = 0,
    this.isActive = true,
    this.syncState = SyncState.confirmed,
  });

  factory ProductVariant.fromJson(Map<String, Object?> json) => ProductVariant(
    id: json['id']! as String,
    productId: json['product_id']! as String,
    label: '${json['label'] ?? 'Standard'}',
    isDefault: parseBool(json['is_default']),
    sku: parseString(json['sku']),
    sellingPrice: parseNumOrNull(json['selling_price']),
    purchasePrice: parseNumOrNull(json['purchase_price']),
    minimumStock: parseNumOrNull(json['minimum_stock']),
    sortOrder: parseNum(json['sort_order']).toInt(),
    isActive: parseBool(json['is_active'], true),
  );

  final String id;
  final String productId;
  final String label;
  final bool isDefault;
  final String? sku;
  final num? sellingPrice;
  final num? purchasePrice;
  final num? minimumStock;
  final int sortOrder;
  final bool isActive;
  final SyncState syncState;
}

class StockBalance {
  const StockBalance({
    required this.variantId,
    required this.productId,
    required this.quantity,
    required this.averageCost,
    this.hasPendingChanges = false,
  });

  factory StockBalance.fromJson(Map<String, Object?> json) => StockBalance(
    variantId: json['variant_id']! as String,
    productId: json['product_id']! as String,
    quantity: parseNum(json['quantity']),
    averageCost: parseNum(json['average_cost']),
  );

  final String variantId;
  final String productId;
  final num quantity;

  /// Coût moyen pondéré (coût de valorisation).
  final num averageCost;

  /// Vrai si des opérations en attente modifient ce solde.
  final bool hasPendingChanges;

  StockBalance copyWith({num? quantity, num? averageCost}) => StockBalance(
    variantId: variantId,
    productId: productId,
    quantity: quantity ?? this.quantity,
    averageCost: averageCost ?? this.averageCost,
    hasPendingChanges: true,
  );
}

class StockMovement {
  const StockMovement({
    required this.id,
    required this.productId,
    required this.variantId,
    required this.type,
    required this.quantity,
    required this.unitCost,
    required this.occurredAt,
    this.notes,
    this.referenceLabel,
    this.syncState = SyncState.confirmed,
  });

  factory StockMovement.fromJson(Map<String, Object?> json) => StockMovement(
    id: json['id']! as String,
    productId: json['product_id']! as String,
    variantId: json['variant_id']! as String,
    type: '${json['movement_type']}',
    quantity: parseNum(json['quantity']),
    unitCost: parseNum(json['unit_cost']),
    occurredAt: parseDate(json['occurred_at']) ?? DateTime(1970),
    notes: parseString(json['notes']),
    referenceLabel: parseString(json['reference_label']),
  );

  final String id;
  final String productId;
  final String variantId;
  final String type;
  final num quantity;
  final num unitCost;
  final DateTime occurredAt;
  final String? notes;
  final String? referenceLabel;
  final SyncState syncState;
}

class SaleItem {
  const SaleItem({
    required this.id,
    required this.saleId,
    required this.productId,
    required this.variantId,
    required this.quantity,
    required this.unitPrice,
    required this.unitCost,
    required this.lineTotal,
    this.productName,
    this.variantLabel,
  });

  factory SaleItem.fromJson(Map<String, Object?> json) => SaleItem(
    id: json['id']! as String,
    saleId: json['sale_id']! as String,
    productId: json['product_id']! as String,
    variantId: json['variant_id']! as String,
    quantity: parseNum(json['quantity']),
    unitPrice: parseNum(json['unit_price']),
    unitCost: parseNum(json['unit_cost']),
    lineTotal: parseNum(json['line_total']),
    productName: parseString(json['product_name_snapshot']),
    variantLabel: parseString(json['variant_label_snapshot']),
  );

  final String id;
  final String saleId;
  final String productId;
  final String variantId;
  final num quantity;
  final num unitPrice;

  /// Coût historique retenu pour la marge.
  final num unitCost;
  final num lineTotal;
  final String? productName;
  final String? variantLabel;
}

class Sale {
  const Sale({
    required this.id,
    required this.status,
    required this.saleDate,
    required this.totalAmount,
    this.documentNumber,
    this.customerId,
    this.orderId,
    this.subtotal = 0,
    this.discountAmount = 0,
    this.paidAmount = 0,
    this.returnedAmount = 0,
    this.balanceDue = 0,
    this.dueDate,
    this.items = const [],
    this.syncState = SyncState.confirmed,
  });

  factory Sale.fromJson(Map<String, Object?> json, List<SaleItem> items) =>
      Sale(
        id: json['id']! as String,
        status: '${json['status']}',
        saleDate: parseDate(json['sale_date']) ?? DateTime(1970),
        documentNumber: parseString(json['document_number']),
        customerId: parseString(json['customer_id']),
        orderId: parseString(json['order_id']),
        subtotal: parseNum(json['subtotal']),
        discountAmount: parseNum(json['discount_amount']),
        totalAmount: parseNum(json['total_amount']),
        paidAmount: parseNum(json['paid_amount']),
        returnedAmount: parseNum(json['returned_amount']),
        balanceDue: parseNum(json['balance_due']),
        dueDate: parseCalendarDate(json['due_date']),
        items: items,
      );

  final String id;
  final String status;
  final DateTime saleDate;
  final String? documentNumber;
  final String? customerId;
  final String? orderId;
  final num subtotal;
  final num discountAmount;
  final num totalAmount;
  final num paidAmount;
  final num returnedAmount;
  final num balanceDue;
  final DateTime? dueDate;
  final List<SaleItem> items;
  final SyncState syncState;

  bool get isCancelled => status == 'cancelled';

  bool get isValidated =>
      const {'validated', 'partially_paid', 'paid'}.contains(status);

  Sale copyWith({
    String? status,
    num? paidAmount,
    num? balanceDue,
    num? returnedAmount,
  }) => Sale(
    id: id,
    status: status ?? this.status,
    saleDate: saleDate,
    documentNumber: documentNumber,
    customerId: customerId,
    orderId: orderId,
    subtotal: subtotal,
    discountAmount: discountAmount,
    totalAmount: totalAmount,
    paidAmount: paidAmount ?? this.paidAmount,
    returnedAmount: returnedAmount ?? this.returnedAmount,
    balanceDue: balanceDue ?? this.balanceDue,
    dueDate: dueDate,
    items: items,
    syncState: SyncState.pending,
  );
}

class SaleReturn {
  const SaleReturn({
    required this.id,
    required this.saleId,
    required this.status,
    required this.restock,
    required this.totalAmount,
    required this.validatedAt,
    this.items = const {},
  });

  factory SaleReturn.fromJson(
    Map<String, Object?> json,
    Map<String, num> items,
  ) => SaleReturn(
    id: json['id']! as String,
    saleId: json['sale_id']! as String,
    status: '${json['status']}',
    restock: parseBool(json['restock']),
    totalAmount: parseNum(json['total_amount']),
    validatedAt: parseDate(json['validated_at']),
    items: items,
  );

  final String id;
  final String saleId;
  final String status;
  final bool restock;
  final num totalAmount;
  final DateTime? validatedAt;

  /// Quantité retournée par ligne de vente.
  final Map<String, num> items;
}

class Payment {
  const Payment({
    required this.id,
    required this.amount,
    required this.paidAt,
    this.saleId,
    this.orderId,
    this.purchaseId,
    this.paymentType = 'charge',
    this.method = 'cash',
    this.status = 'confirmed',
    this.reference,
    this.notes,
    this.syncState = SyncState.confirmed,
  });

  factory Payment.fromJson(Map<String, Object?> json) => Payment(
    id: json['id']! as String,
    amount: parseNum(json['amount']),
    paidAt: parseDate(json['paid_at']) ?? DateTime(1970),
    saleId: parseString(json['sale_id']),
    orderId: parseString(json['order_id']),
    purchaseId: parseString(json['purchase_id']),
    paymentType: '${json['payment_type'] ?? 'charge'}',
    method: '${json['method'] ?? 'cash'}',
    status: '${json['status'] ?? 'confirmed'}',
    reference: parseString(json['reference']),
    notes: parseString(json['notes']),
  );

  final String id;
  final num amount;
  final DateTime paidAt;
  final String? saleId;
  final String? orderId;
  final String? purchaseId;
  final String paymentType;
  final String method;
  final String status;
  final String? reference;
  final String? notes;
  final SyncState syncState;

  bool get isRefund => paymentType == 'refund';
}

class OrderItem {
  const OrderItem({
    required this.productId,
    required this.variantId,
    required this.quantity,
    required this.unitPrice,
    this.productName,
    this.variantLabel,
  });

  factory OrderItem.fromJson(Map<String, Object?> json) => OrderItem(
    productId: json['product_id']! as String,
    variantId: json['variant_id']! as String,
    quantity: parseNum(json['quantity']),
    unitPrice: parseNum(json['unit_price']),
    productName: parseString(json['product_name_snapshot']),
    variantLabel: parseString(json['variant_label_snapshot']),
  );

  final String productId;
  final String variantId;
  final num quantity;
  final num unitPrice;
  final String? productName;
  final String? variantLabel;
}

class Order {
  const Order({
    required this.id,
    required this.customerId,
    required this.status,
    required this.totalAmount,
    this.documentNumber,
    this.orderDate,
    this.dueDate,
    this.discountAmount = 0,
    this.paidAmount = 0,
    this.balanceDue = 0,
    this.saleId,
    this.items = const [],
    this.syncState = SyncState.confirmed,
  });

  factory Order.fromJson(Map<String, Object?> json, List<OrderItem> items) =>
      Order(
        id: json['id']! as String,
        customerId: json['customer_id']! as String,
        status: '${json['status']}',
        totalAmount: parseNum(json['total_amount']),
        documentNumber: parseString(json['document_number']),
        orderDate: parseDate(json['order_date']),
        dueDate: parseCalendarDate(json['due_date']),
        discountAmount: parseNum(json['discount_amount']),
        paidAmount: parseNum(json['paid_amount']),
        balanceDue: parseNum(json['balance_due']),
        saleId: parseString(json['sale_id']),
        items: items,
      );

  final String id;
  final String customerId;
  final String status;
  final num totalAmount;
  final String? documentNumber;
  final DateTime? orderDate;
  final DateTime? dueDate;
  final num discountAmount;
  final num paidAmount;
  final num balanceDue;
  final String? saleId;
  final List<OrderItem> items;
  final SyncState syncState;

  bool get isOpen => const {'pending', 'confirmed', 'ready'}.contains(status);

  Order copyWith({
    String? status,
    num? paidAmount,
    num? balanceDue,
    String? saleId,
  }) => Order(
    id: id,
    customerId: customerId,
    status: status ?? this.status,
    totalAmount: totalAmount,
    documentNumber: documentNumber,
    orderDate: orderDate,
    dueDate: dueDate,
    discountAmount: discountAmount,
    paidAmount: paidAmount ?? this.paidAmount,
    balanceDue: balanceDue ?? this.balanceDue,
    saleId: saleId ?? this.saleId,
    items: items,
    syncState: SyncState.pending,
  );
}

class Supplier {
  const Supplier({
    required this.id,
    required this.name,
    this.phone,
    this.email,
    this.address,
    this.locality,
    this.notes,
    this.isActive = true,
    this.syncState = SyncState.confirmed,
  });

  factory Supplier.fromJson(Map<String, Object?> json) => Supplier(
    id: json['id']! as String,
    name: '${json['name']}',
    phone: parseString(json['phone']),
    email: parseString(json['email']),
    address: parseString(json['address']),
    locality: parseString(json['locality']),
    notes: parseString(json['notes']),
    isActive: parseBool(json['is_active'], true),
  );

  final String id;
  final String name;
  final String? phone;
  final String? email;
  final String? address;
  final String? locality;
  final String? notes;
  final bool isActive;
  final SyncState syncState;
}

class Customer {
  const Customer({
    required this.id,
    required this.name,
    this.phone,
    this.notes,
    this.isActive = true,
    this.syncState = SyncState.confirmed,
  });

  factory Customer.fromJson(Map<String, Object?> json) => Customer(
    id: json['id']! as String,
    name: '${json['name']}',
    phone: parseString(json['phone']),
    notes: parseString(json['notes']),
    isActive: parseBool(json['is_active'], true),
  );

  final String id;
  final String name;
  final String? phone;
  final String? notes;
  final bool isActive;
  final SyncState syncState;
}

class ExpenseCategory {
  const ExpenseCategory({required this.id, required this.name});

  factory ExpenseCategory.fromJson(Map<String, Object?> json) =>
      ExpenseCategory(id: json['id']! as String, name: '${json['name']}');

  final String id;
  final String name;
}

class Expense {
  const Expense({
    required this.id,
    required this.label,
    required this.amount,
    required this.date,
    this.categoryId,
    this.paymentMethod = 'cash',
    this.status = 'recorded',
    this.syncState = SyncState.confirmed,
  });

  factory Expense.fromJson(Map<String, Object?> json) => Expense(
    id: json['id']! as String,
    label: '${json['label']}',
    amount: parseNum(json['amount']),
    date: _parseCalendarDate(json['expense_date']) ?? DateTime(1970),
    categoryId: parseString(json['category_id']),
    paymentMethod: '${json['payment_method'] ?? 'cash'}',
    status: '${json['status'] ?? 'recorded'}',
  );

  final String id;
  final String label;
  final num amount;
  final DateTime date;
  final String? categoryId;
  final String paymentMethod;
  final String status;
  final SyncState syncState;

  bool get isCancelled => status == 'cancelled';

  Expense cancelled() => Expense(
    id: id,
    label: label,
    amount: amount,
    date: date,
    categoryId: categoryId,
    paymentMethod: paymentMethod,
    status: 'cancelled',
    syncState: SyncState.pending,
  );
}

/// Une date calendaire (`2026-11-19`) reste ce jour-là, sans fuseau.
DateTime? _parseCalendarDate(Object? value) {
  if (value is! String) return null;
  final parsed = DateTime.tryParse(value);
  return parsed == null
      ? null
      : DateTime(parsed.year, parsed.month, parsed.day);
}

DateTime? parseCalendarDate(Object? value) => _parseCalendarDate(value);

/// Événement de l'historique d'une commande (`v_order_events`).
class OrderEvent {
  const OrderEvent({
    required this.orderId,
    required this.action,
    required this.at,
    this.status,
    this.refundAmount,
    this.syncState = SyncState.confirmed,
  });

  factory OrderEvent.fromJson(Map<String, Object?> json) => OrderEvent(
    orderId: '${json['order_id']}',
    action: '${json['action']}',
    at: parseDate(json['created_at']) ?? DateTime(1970),
    status: parseString(json['status']),
    refundAmount: parseNumOrNull(json['refund_amount']),
  );

  final String orderId;

  /// `order.created`, `order.updated`, `order.status`, `order.delivered`,
  /// `order.cancelled`.
  final String action;
  final DateTime at;
  final String? status;
  final num? refundAmount;
  final SyncState syncState;
}
