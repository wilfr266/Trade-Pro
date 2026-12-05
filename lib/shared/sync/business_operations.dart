import 'package:uuid/uuid.dart';

import '../../database/daos/sync_queue_dao.dart';
import '../models/shop_models.dart';

/// Opération métier prête à être placée dans la file hors ligne.
///
/// Les identifiants d'entité sont générés côté client : une vente peut ainsi
/// référencer une taille créée hors ligne juste avant, et le serveur reçoit
/// toujours les mêmes UUID lors d'un nouvel essai.
class PendingOperation {
  const PendingOperation({
    required this.entityType,
    required this.entityId,
    required this.operationType,
    required this.payload,
    this.baseServerVersion,
  });

  final String entityType;
  final String entityId;
  final String operationType;
  final Map<String, Object?> payload;
  final String? baseServerVersion;
}

/// Ligne d'article : une variante (taille) et une quantité.
class ItemLine {
  const ItemLine({
    required this.variantId,
    required this.quantity,
    this.unitPrice,
    this.unitCost,
    this.id,
  });

  final String variantId;
  final num quantity;

  /// Prix de vente négocié ; à défaut, le serveur prend le prix catalogue.
  final num? unitPrice;

  /// Coût d'achat unitaire d'une entrée ; à défaut, le prix d'achat catalogue.
  final num? unitCost;
  final String? id;

  Map<String, Object?> toJson() => {
    'id': ?id,
    'variant_id': variantId,
    'quantity': quantity,
    'unit_price': ?unitPrice,
    'unit_cost': ?unitCost,
  };
}

class PaymentLine {
  const PaymentLine({required this.amount, this.method = PaymentMethod.cash});

  final num amount;
  final PaymentMethod method;

  Map<String, Object?> toJson() => {'amount': amount, 'method': method.code};
}

enum PaymentMethod {
  cash('cash'),
  wave('wave'),
  orangeMoney('orange_money'),
  mtnMoney('mtn_money'),
  moovMoney('moov_money'),
  bank('bank'),
  other('other');

  const PaymentMethod(this.code);

  final String code;
}

/// Mouvements manuels autorisés hors vente, entrée et pointage.
enum ManualMovement {
  openingBalance('opening_balance'),
  positiveAdjustment('positive_adjustment'),
  negativeAdjustment('negative_adjustment'),
  loss('loss'),
  damage('damage'),
  internalUse('internal_use'),
  supplierReturn('supplier_return'),
  customerReturn('customer_return');

  const ManualMovement(this.code);

  final String code;
}

class VariantDraft {
  const VariantDraft({
    required this.label,
    this.id,
    this.sellingPrice,
    this.isActive,
    this.sortOrder,
    this.openingQuantity,
  });

  final String label;
  final String? id;
  final num? sellingPrice;

  /// Stock initial de la taille (création d'un produit uniquement).
  final num? openingQuantity;

  /// `false` désactive une taille sans la supprimer (historique conservé).
  final bool? isActive;
  final int? sortOrder;
}

/// Catalogue des opérations acceptées par la RPC `apply_sync_operation`.
abstract final class BusinessOperations {
  static const _uuid = Uuid();

  static String newId() => _uuid.v4();

  static String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  static PendingOperation upsertSupplier({
    String? supplierId,
    required String name,
    String? phone,
    String? email,
    String? address,
    String? locality,
    String? notes,
    bool isActive = true,
  }) => PendingOperation(
    entityType: 'supplier',
    entityId: supplierId ?? newId(),
    operationType: 'supplier.upsert',
    payload: {
      'name': name,
      'phone': ?phone,
      'email': ?email,
      'address': ?address,
      'locality': ?locality,
      'notes': ?notes,
      'is_active': isActive,
    },
  );

  static PendingOperation deleteSupplier(String supplierId) => PendingOperation(
    entityType: 'supplier',
    entityId: supplierId,
    operationType: 'supplier.delete',
    payload: const {'deleted': true},
  );

  /// Produit et tailles en une opération. Sans taille, une variante
  /// « Standard » est créée avec un UUID connu du client.
  static PendingOperation upsertProduct({
    String? productId,
    required String name,
    num? purchasePrice,
    num? sellingPrice,
    num? minimumStock,
    String? sku,
    String? barcode,
    String? categoryId,
    String? description,
    String? imagePath,
    bool? isActive,
    String? unitId,
    String? brand,
    List<ProductAttribute>? attributes,
    List<VariantDraft> sizes = const [],
    String? baseServerVersion,
  }) {
    final isNew = productId == null;
    final id = productId ?? newId();
    final variants = [
      for (final (index, size) in sizes.indexed)
        {
          'id': size.id ?? newId(),
          'label': size.label,
          'sort_order': size.sortOrder ?? index,
          'selling_price': ?size.sellingPrice,
          'is_active': ?size.isActive,
        },
    ];
    if (isNew && variants.isEmpty) {
      variants.add({'id': newId(), 'label': 'Standard', 'is_default': true});
    }
    return PendingOperation(
      entityType: 'product',
      entityId: id,
      operationType: 'product.upsert',
      baseServerVersion: baseServerVersion,
      payload: {
        'name': name,
        'purchase_price': ?purchasePrice,
        'selling_price': ?sellingPrice,
        'minimum_stock': ?minimumStock,
        'sku': ?sku,
        'barcode': ?barcode,
        'category_id': ?categoryId,
        'description': ?description,
        'image_path': ?imagePath,
        'is_active': ?isActive,
        'unit_id': ?unitId,
        'brand': ?brand,
        if (attributes != null && attributes.isNotEmpty)
          'attributes': [for (final a in attributes) a.toJson()],
        if (variants.isNotEmpty) 'variants': variants,
      },
    );
  }

  /// Nouveau produit avec son stock initial, en UNE opération : le serveur
  /// crée le produit, ses tailles et les mouvements « Stock initial »
  /// (`opening_balance`) dans la même transaction. Une nouvelle tentative
  /// porte le même identifiant d'opération : rien n'est compté deux fois.
  ///
  /// Sans aucune quantité positive, c'est une création simple
  /// (`product.upsert`), identique à l'existant.
  static PendingOperation createProduct({
    required String name,
    num? purchasePrice,
    num? sellingPrice,
    num? minimumStock,
    String? sku,
    String? categoryId,
    String? description,
    String? barcode,
    String? unitId,
    String? brand,
    List<ProductAttribute>? attributes,
    List<VariantDraft> sizes = const [],
    num? standardOpeningQuantity,
    DateTime? occurredAt,
  }) {
    final quantities = [
      for (final size in sizes) size.openingQuantity,
      if (sizes.isEmpty) standardOpeningQuantity,
    ];
    for (final quantity in quantities) {
      if (quantity != null && quantity < 0) {
        throw ArgumentError.value(quantity, 'openingQuantity');
      }
    }
    final product = upsertProduct(
      name: name,
      purchasePrice: purchasePrice,
      sellingPrice: sellingPrice,
      minimumStock: minimumStock,
      sku: sku,
      categoryId: categoryId,
      description: description,
      barcode: barcode,
      unitId: unitId,
      brand: brand,
      attributes: attributes,
      sizes: sizes,
    );
    final variants = (product.payload['variants']! as List)
        .cast<Map<String, Object?>>();
    final initialStock = [
      for (final (index, variant) in variants.indexed)
        if ((quantities[index] ?? 0) > 0)
          {
            'variant_id': variant['id'],
            'quantity': quantities[index],
            'unit_cost': ?purchasePrice,
          },
    ];
    if (initialStock.isEmpty) return product;
    return PendingOperation(
      entityType: 'product',
      entityId: product.entityId,
      operationType: 'product.create',
      payload: {
        ...product.payload,
        'initial_stock': initialStock,
        'occurred_at': (occurredAt ?? DateTime.now()).toUtc().toIso8601String(),
      },
    );
  }

  /// Catégorie libre du commerçant (création, renommage, suppression
  /// logique par `isActive: false` : l'historique reste intact).
  static PendingOperation upsertCategory({
    String? id,
    String? name,
    bool? isActive,
  }) => PendingOperation(
    entityType: 'product_category',
    entityId: id ?? newId(),
    operationType: 'category.upsert',
    payload: {'name': ?name, 'is_active': ?isActive},
  );

  /// Unité de mesure du commerçant. `decimalPlaces` : 0 à 3 décimales.
  static PendingOperation upsertUnit({
    String? id,
    String? name,
    String? abbreviation,
    int? decimalPlaces,
    bool? isActive,
  }) {
    if (decimalPlaces != null && (decimalPlaces < 0 || decimalPlaces > 3)) {
      throw ArgumentError.value(decimalPlaces, 'decimalPlaces');
    }
    return PendingOperation(
      entityType: 'product_unit',
      entityId: id ?? newId(),
      operationType: 'unit.upsert',
      payload: {
        'name': ?name,
        'abbreviation': ?abbreviation,
        'decimal_places': ?decimalPlaces,
        'is_active': ?isActive,
      },
    );
  }

  static PendingOperation stockEntry({
    required List<ItemLine> items,
    required num paidAmount,
    PaymentMethod method = PaymentMethod.cash,
    String? supplierId,
    String? supplierName,
    String? reference,
    String? invoiceReference,
    String? deliveryReference,
    String? notes,
    DateTime? date,
    DateTime? dispatchedAt,
    DateTime? receivedAt,
  }) {
    _requireItems(items);
    return PendingOperation(
      entityType: 'purchase',
      entityId: newId(),
      operationType: 'stock.entry',
      payload: {
        'items': [for (final item in items) item.toJson()],
        'paid_amount': paidAmount,
        'payment_method': method.code,
        'supplier_id': ?supplierId,
        'supplier_name': ?supplierName,
        'reference': ?reference,
        'document_number': ?invoiceReference,
        'delivery_reference': ?deliveryReference,
        'invoice_reference': ?invoiceReference,
        'dispatched_at': ?dispatchedAt?.toUtc().toIso8601String(),
        'received_at': ?receivedAt?.toUtc().toIso8601String(),
        'notes': ?notes,
        'purchase_date': ?date?.toUtc().toIso8601String(),
      },
    );
  }

  static PendingOperation stockMovement({
    required String variantId,
    required ManualMovement type,
    required num quantity,
    num? unitCost,
    String? reason,
    DateTime? occurredAt,
  }) {
    if (quantity <= 0) throw ArgumentError.value(quantity, 'quantity');
    return PendingOperation(
      entityType: 'product_variant',
      entityId: variantId,
      operationType: 'stock.adjust',
      payload: {
        'movement_type': type.code,
        'quantity': quantity,
        'unit_cost': ?unitCost,
        'notes': ?reason,
        'occurred_at': ?occurredAt?.toUtc().toIso8601String(),
      },
    );
  }

  /// Pointage : `expectedQuantities` est le stock théorique affiché pendant
  /// le comptage ; le serveur signale un conflit s'il a changé depuis.
  static PendingOperation stockCount({
    required Map<String, num> countedByVariant,
    Map<String, num> expectedQuantities = const {},
    String? notes,
    bool force = false,
    DateTime? countedAt,
  }) {
    if (countedByVariant.isEmpty) throw ArgumentError('Aucune ligne comptée.');
    return PendingOperation(
      entityType: 'inventory_session',
      entityId: newId(),
      operationType: 'inventory.validate',
      payload: {
        'items': [
          for (final entry in countedByVariant.entries)
            {
              'variant_id': entry.key,
              'counted_quantity': entry.value,
              'expected_quantity': ?expectedQuantities[entry.key],
            },
        ],
        'notes': ?notes,
        'force': force,
        'counted_at': ?countedAt?.toUtc().toIso8601String(),
      },
    );
  }

  static PendingOperation sale({
    required List<ItemLine> items,
    List<PaymentLine> payments = const [],
    String? customerId,
    num? discountAmount,
    DateTime? saleDate,
    DateTime? dueDate,
    String? notes,
    String? saleId,
  }) {
    _requireItems(items);
    return PendingOperation(
      entityType: 'sale',
      entityId: saleId ?? newId(),
      operationType: 'sale.post',
      payload: {
        'items': [for (final item in items) item.toJson()],
        'payments': [for (final payment in payments) payment.toJson()],
        'customer_id': ?customerId,
        'discount_amount': ?discountAmount,
        'sale_date': (saleDate ?? DateTime.now()).toUtc().toIso8601String(),
        'due_date': ?(dueDate == null ? null : _date(dueDate)),
        'notes': ?notes,
      },
    );
  }

  static PendingOperation cancelSale({
    required String saleId,
    required String reason,
    PaymentMethod refundMethod = PaymentMethod.cash,
    DateTime? cancelledAt,
  }) => PendingOperation(
    entityType: 'sale',
    entityId: saleId,
    operationType: 'sale.cancel',
    payload: {
      'reason': reason,
      'refund_method': refundMethod.code,
      'cancelled_at': (cancelledAt ?? DateTime.now()).toUtc().toIso8601String(),
    },
  );

  static PendingOperation recordPayment({
    required String documentType,
    required String documentId,
    required num amount,
    PaymentMethod method = PaymentMethod.cash,
    DateTime? paidAt,
    String? reference,
    String? notes,
  }) {
    if (amount <= 0) throw ArgumentError.value(amount, 'amount');
    if (!const {'sale', 'order', 'purchase'}.contains(documentType)) {
      throw ArgumentError.value(documentType, 'documentType');
    }
    return PendingOperation(
      entityType: 'payment',
      entityId: newId(),
      operationType: 'payment.record',
      payload: {
        'document_type': documentType,
        'document_id': documentId,
        'amount': amount,
        'method': method.code,
        'paid_at': (paidAt ?? DateTime.now()).toUtc().toIso8601String(),
        'reference': ?reference,
        'notes': ?notes,
      },
    );
  }

  /// Règlement global : affecté aux ventes ouvertes les plus anciennes.
  static PendingOperation customerPayment({
    required String customerId,
    required num amount,
    PaymentMethod method = PaymentMethod.cash,
    DateTime? paidAt,
    String? reference,
    String? notes,
  }) {
    if (amount <= 0) throw ArgumentError.value(amount, 'amount');
    return PendingOperation(
      entityType: 'customer',
      entityId: customerId,
      operationType: 'customer.payment',
      payload: {
        'amount': amount,
        'method': method.code,
        'paid_at': (paidAt ?? DateTime.now()).toUtc().toIso8601String(),
        'reference': ?reference,
        'notes': ?notes,
      },
    );
  }

  static PendingOperation upsertCustomer({
    String? customerId,
    required String name,
    String? phone,
    String? notes,
    String? baseServerVersion,
  }) => PendingOperation(
    entityType: 'customer',
    entityId: customerId ?? newId(),
    operationType: 'customer.upsert',
    baseServerVersion: baseServerVersion,
    // Clés toujours présentes : une valeur vide efface le champ côté serveur.
    payload: {'name': name, 'phone': phone, 'notes': notes},
  );

  /// Modification d'un produit existant. [fields] ne contient que les champs
  /// modifiables (une valeur `null` efface le champ). Le prix d'achat ne
  /// sert qu'aux entrées futures : coûts des ventes passées et CMP inchangés.
  static PendingOperation updateProduct({
    required String productId,
    required Map<String, Object?> fields,
    List<VariantDraft> sizes = const [],
    String? baseServerVersion,
  }) {
    const allowed = {
      'name',
      'sku',
      'barcode',
      'category_id',
      'description',
      'purchase_price',
      'selling_price',
      'minimum_stock',
      'is_active',
      'unit_id',
      'brand',
      'attributes',
    };
    final unknown = fields.keys.where((key) => !allowed.contains(key));
    if (unknown.isNotEmpty) throw ArgumentError.value(unknown, 'fields');
    return PendingOperation(
      entityType: 'product',
      entityId: productId,
      operationType: 'product.upsert',
      baseServerVersion: baseServerVersion,
      payload: {
        ...fields,
        if (sizes.isNotEmpty)
          'variants': [
            for (final (index, size) in sizes.indexed)
              {
                'id': size.id ?? newId(),
                'label': size.label,
                'sort_order': size.sortOrder ?? index,
                'is_active': ?size.isActive,
              },
          ],
      },
    );
  }

  static PendingOperation createOrder({
    required String customerId,
    required List<ItemLine> items,
    DateTime? dueDate,
    PaymentLine? advance,
    num? discountAmount,
    String? notes,
    String? orderId,
  }) {
    _requireItems(items);
    return PendingOperation(
      entityType: 'order',
      entityId: orderId ?? newId(),
      operationType: 'order.upsert',
      payload: {
        'customer_id': customerId,
        'items': [for (final item in items) item.toJson()],
        'due_date': ?(dueDate == null ? null : _date(dueDate)),
        'advance': ?advance?.toJson(),
        'discount_amount': ?discountAmount,
        'notes': ?notes,
      },
    );
  }

  static PendingOperation setOrderStatus(String orderId, String status) {
    if (!const {'pending', 'confirmed', 'ready'}.contains(status)) {
      throw ArgumentError.value(status, 'status');
    }
    return PendingOperation(
      entityType: 'order',
      entityId: orderId,
      operationType: 'order.set_status',
      payload: {'status': status},
    );
  }

  /// La livraison crée l'unique vente de la commande (UUID fourni ici).
  static PendingOperation deliverOrder({
    required String orderId,
    List<PaymentLine> payments = const [],
    DateTime? deliveredAt,
  }) => PendingOperation(
    entityType: 'order',
    entityId: orderId,
    operationType: 'order.deliver',
    payload: {
      'sale_id': newId(),
      'payments': [for (final payment in payments) payment.toJson()],
      'delivered_at': (deliveredAt ?? DateTime.now()).toUtc().toIso8601String(),
    },
  );

  /// [refundAmount] : avance réellement rendue (0 = conservée, `null` = tout).
  static PendingOperation cancelOrder({
    required String orderId,
    String? reason,
    num? refundAmount,
    PaymentMethod refundMethod = PaymentMethod.cash,
    DateTime? cancelledAt,
  }) => PendingOperation(
    entityType: 'order',
    entityId: orderId,
    operationType: 'order.cancel',
    payload: {
      'reason': ?reason,
      'refund_amount': ?refundAmount,
      'refund_method': refundMethod.code,
      'cancelled_at': (cancelledAt ?? DateTime.now()).toUtc().toIso8601String(),
    },
  );

  /// Paramètres de la boutique (l'identifiant est celui du propriétaire ;
  /// le serveur le vérifie avec la session).
  static PendingOperation updateSettings({
    required String ownerId,
    required Map<String, Object?> changes,
    String? baseServerVersion,
  }) {
    const allowed = {
      'business_name',
      'phone',
      'contact_email',
      'address',
      'locality',
      'allow_negative_stock',
      'payment_reminder_days',
    };
    final unknown = changes.keys.where((key) => !allowed.contains(key));
    if (unknown.isNotEmpty) throw ArgumentError.value(unknown, 'changes');
    return PendingOperation(
      entityType: 'business_settings',
      entityId: ownerId,
      operationType: 'settings.update',
      baseServerVersion: baseServerVersion,
      payload: changes,
    );
  }

  /// Photo principale d'un produit. Le fichier, déjà enregistré sur la
  /// tablette, est envoyé à `<owner>/products/<produit>/<photo>.<ext>` ;
  /// l'UUID de la photo rend chaque nouvel essai idempotent.
  static PendingOperation productPhoto({
    required String ownerId,
    required String productId,
    required String photoId,
    required String extension,
    required String localPath,
    required String contentType,
    String? previousPath,
  }) => PendingOperation(
    entityType: 'product',
    entityId: productId,
    operationType: 'product.photo',
    payload: {
      'local_path': localPath,
      'storage_path': '$ownerId/products/$productId/$photoId.$extension',
      'content_type': contentType,
      'previous_path': ?previousPath,
    },
  );

  static PendingOperation expense({
    required String label,
    required num amount,
    String? categoryId,
    DateTime? date,
    PaymentMethod method = PaymentMethod.cash,
    String? reference,
    String? notes,
  }) {
    if (amount <= 0) throw ArgumentError.value(amount, 'amount');
    return PendingOperation(
      entityType: 'expense',
      entityId: newId(),
      operationType: 'expense.record',
      payload: {
        'label': label,
        'amount': amount,
        'category_id': ?categoryId,
        'expense_date': _date(date ?? DateTime.now()),
        'payment_method': method.code,
        'reference': ?reference,
        'notes': ?notes,
      },
    );
  }

  static PendingOperation cancelExpense(String expenseId, {String? reason}) =>
      PendingOperation(
        entityType: 'expense',
        entityId: expenseId,
        operationType: 'expense.cancel',
        payload: {'reason': ?reason},
      );

  static void _requireItems(List<ItemLine> items) {
    if (items.isEmpty) throw ArgumentError('Au moins un article est requis.');
    for (final item in items) {
      if (item.quantity <= 0) {
        throw ArgumentError.value(item.quantity, 'quantity');
      }
    }
  }
}

extension BusinessOperationQueue on SyncQueueDao {
  /// Persiste l'opération localement ; elle ne sera marquée synchronisée
  /// qu'après un reçu serveur concordant.
  Future<String> enqueueOperation(String ownerId, PendingOperation operation) =>
      enqueue(
        ownerId: ownerId,
        entityType: operation.entityType,
        entityId: operation.entityId,
        operationType: operation.operationType,
        payload: operation.payload,
        baseServerVersion: operation.baseServerVersion,
      );
}
