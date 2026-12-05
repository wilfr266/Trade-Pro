import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/features/customers/application/customer_summary.dart';
import 'package:gestion_stock/features/reports/application/snapshot_financials.dart';
import 'package:gestion_stock/features/reports/domain/report_period.dart';
import 'package:gestion_stock/shared/data/shop_snapshot.dart';
import 'package:gestion_stock/shared/models/shop_models.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/repositories/shop_repository.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';

import '../helpers/pump_app.dart';
import '../helpers/shop_fixtures.dart';

SyncOperation _op(
  PendingOperation pending, {
  SyncQueueStatus status = SyncQueueStatus.pending,
  String? id,
}) => operation(
  pending.operationType,
  pending.entityType,
  pending.entityId,
  pending.payload,
  status: status,
  id:
      id ??
      '${pending.operationType}-${pending.entityId}-${pending.payload.hashCode}',
);

void main() {
  late CacheFixture cache;
  final today = DateTime(2026, 11, 19);

  setUp(() => cache = demoShop());

  group('commandes', () {
    test(
      'création : plusieurs produits et tailles, avance, stock inchangé',
      () {
        final order = BusinessOperations.createOrder(
          orderId: 'o-new',
          customerId: 'ali',
          items: const [
            ItemLine(variantId: 'shirt-M', quantity: 2),
            ItemLine(variantId: 'shirt-L', quantity: 1, unitPrice: 7500),
            ItemLine(variantId: 'bag-Standard', quantity: 1),
          ],
          advance: const PaymentLine(amount: 10000, method: PaymentMethod.wave),
          discountAmount: 500,
          dueDate: DateTime(2026, 11, 25),
        );
        final before = cache.snapshot();
        final snapshot = cache.snapshot(operations: [_op(order)]);

        final projected = snapshot.orders['o-new']!;
        expect(projected.items, hasLength(3));
        // 2 × 8 000 + 7 500 + 3 500 − 500 de remise.
        expect(projected.totalAmount, 26500);
        expect(projected.paidAmount, 10000);
        expect(projected.balanceDue, 16500);
        expect(projected.syncState, SyncState.pending);
        for (final variant in ['shirt-M', 'shirt-L', 'bag-Standard']) {
          expect(
            snapshot.quantityOfVariant(variant),
            before.quantityOfVariant(variant),
            reason: 'une commande ne sort pas le stock ($variant)',
          );
        }
        // L'avance est un encaissement, pas un chiffre d'affaires.
        final day = summarizeSnapshot(snapshot, ReportPeriod.day(today));
        expect(day.revenue, 40000);
        expect(snapshot.orderEvents['o-new']!.single.action, 'order.created');
      },
    );

    test('livraison : une vente, une sortie de stock, commande livrée', () {
      final deliver = BusinessOperations.deliverOrder(
        orderId: 'o-today',
        payments: const [PaymentLine(amount: 16000)],
      );
      final saleId = deliver.payload['sale_id']! as String;
      final snapshot = cache.snapshot(operations: [_op(deliver)]);

      expect(snapshot.orders['o-today']!.status, 'delivered');
      expect(snapshot.orders['o-today']!.saleId, saleId);
      expect(snapshot.sales[saleId]!.orderId, 'o-today');
      expect(snapshot.sales[saleId]!.totalAmount, 16000);
      expect(snapshot.sales[saleId]!.status, 'paid');
      expect(snapshot.quantityOfVariant('shirt-S'), 4);
      expect(snapshot.quantityOfVariant('shirt-XL'), 3);
    });

    test('une seconde livraison ne crée ni vente ni sortie supplémentaire', () {
      final first = BusinessOperations.deliverOrder(orderId: 'o-today');
      final second = BusinessOperations.deliverOrder(orderId: 'o-today');
      final snapshot = cache.snapshot(
        operations: [
          _op(first, id: 'd1'),
          _op(second, id: 'd2'),
        ],
      );
      expect(
        snapshot.sales.values.where((s) => s.orderId == 'o-today'),
        hasLength(1),
      );
      expect(snapshot.quantityOfVariant('shirt-S'), 4);
      expect(snapshot.projectedOperationIds, {'d1'});
    });

    test('annulation : avance remboursée ou conservée, jamais effacée', () {
      cache.order(
        'o-adv',
        customerId: 'ali',
        dueDate: DateTime(2026, 11, 30),
        total: 8000,
        paid: 3000,
        items: [
          (variantId: 'shirt-M', productId: 'shirt', quantity: 1, price: 8000),
        ],
      );
      final refundAll = cache.snapshot(
        operations: [_op(BusinessOperations.cancelOrder(orderId: 'o-adv'))],
      );
      expect(refundAll.orders['o-adv']!.status, 'cancelled');
      expect(
        refundAll.payments
            .where((p) => p.orderId == 'o-adv' && p.isRefund)
            .single
            .amount,
        3000,
      );
      expect(
        refundAll.payments.where((p) => p.orderId == 'o-adv' && !p.isRefund),
        hasLength(1),
        reason: 'l’avance reste dans l’historique',
      );

      final keep = cache.snapshot(
        operations: [
          _op(
            BusinessOperations.cancelOrder(orderId: 'o-adv', refundAmount: 0),
          ),
        ],
      );
      expect(
        keep.payments.where((p) => p.isRefund && p.orderId == 'o-adv'),
        isEmpty,
      );
      expect(keep.orders['o-adv']!.status, 'cancelled');
      expect(keep.sales.values.where((s) => s.orderId == 'o-adv'), isEmpty);
    });

    test('changement de statut tracé dans l’historique', () {
      final snapshot = cache.snapshot(
        operations: [
          _op(BusinessOperations.setOrderStatus('o-today', 'ready')),
        ],
      );
      expect(snapshot.orders['o-today']!.status, 'ready');
      final event = snapshot.orderEvents['o-today']!.single;
      expect(event.action, 'order.status');
      expect(event.status, 'ready');
      expect(event.syncState, SyncState.pending);
    });
  });

  group('clients et paiements', () {
    test('création puis modification d’un client', () {
      final create = BusinessOperations.upsertCustomer(
        customerId: 'c-new',
        name: 'Fatou Diallo',
        phone: '0102030405',
      );
      final edit = BusinessOperations.upsertCustomer(
        customerId: 'c-new',
        name: 'Fatou Diallo Bamba',
        phone: null,
      );
      final snapshot = cache.snapshot(
        operations: [
          _op(create, id: 'c1'),
          _op(edit, id: 'c2'),
        ],
      );
      final customer = snapshot.customers['c-new']!;
      expect(customer.name, 'Fatou Diallo Bamba');
      expect(customer.phone, isNull, reason: 'champ effacé explicitement');
    });

    test('solde dû, paiement partiel puis total', () {
      expect(
        summarizeCustomer(
          cache.snapshot(),
          cache.snapshot().customers['awa']!,
        ).due,
        11000,
      );
      final partial = BusinessOperations.recordPayment(
        documentType: 'sale',
        documentId: 'credit',
        amount: 4000,
        paidAt: DateTime(2026, 11, 20, 9),
      );
      var snapshot = cache.snapshot(operations: [_op(partial, id: 'p1')]);
      expect(snapshot.sales['credit']!.balanceDue, 7000);
      expect(snapshot.sales['credit']!.status, 'partially_paid');
      expect(snapshot.sales['credit']!.saleDate, DateTime(2026, 11, 11, 9));

      final rest = BusinessOperations.customerPayment(
        customerId: 'awa',
        amount: 7000,
      );
      snapshot = cache.snapshot(
        operations: [
          _op(partial, id: 'p1'),
          _op(rest, id: 'p2'),
        ],
      );
      expect(snapshot.sales['credit']!.balanceDue, 0);
      expect(snapshot.sales['credit']!.status, 'paid');
      expect(summarizeCustomer(snapshot, snapshot.customers['awa']!).due, 0);
      // Encaissements datés du jour réel, sans CA rétroactif.
      final day = summarizeSnapshot(
        cache.snapshot(operations: [_op(partial, id: 'p1')]),
        ReportPeriod.day(DateTime(2026, 11, 20)),
      );
      expect(day.cashIn, 4000);
      expect(day.revenue, 0);
    });

    test('montant de paiement non positif refusé avant la file', () {
      expect(
        () => BusinessOperations.recordPayment(
          documentType: 'sale',
          documentId: 'credit',
          amount: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => BusinessOperations.customerPayment(customerId: 'awa', amount: -1),
        throwsArgumentError,
      );
    });

    test('doublons probables et validation du téléphone', () {
      final snapshot = cache.snapshot();
      expect(
        findDuplicateCustomer(
          snapshot,
          name: 'Quelqu’un',
          phone: '+225 07 00 00 00 00',
        )?.id,
        'awa',
      );
      expect(findDuplicateCustomer(snapshot, name: 'ali traoré')?.id, 'ali');
      expect(
        findDuplicateCustomer(snapshot, name: 'Ali Traoré', excludeId: 'ali'),
        isNull,
      );
      expect(validatePhone('07 00 00 00 00'), isNull);
      expect(validatePhone('12'), isNotNull);
      expect(validatePhone('07abc'), isNotNull);
      expect(validatePhone(''), isNull);
    });
  });

  group('ventes', () {
    test(
      'annulation : stock rendu, remboursement, hors CA, une seule fois',
      () {
        // Date fixée : le test ne doit pas dépendre de l'horloge.
        final cancelledAt = DateTime(2026, 11, 19, 15);
        final cancel = BusinessOperations.cancelSale(
          saleId: 'today',
          reason: 'Erreur',
          cancelledAt: cancelledAt,
        );
        final again = BusinessOperations.cancelSale(
          saleId: 'today',
          reason: 'Bis',
          cancelledAt: cancelledAt,
        );
        final snapshot = cache.snapshot(
          operations: [
            _op(cancel, id: 'x1'),
            _op(again, id: 'x2'),
          ],
        );
        expect(snapshot.sales['today']!.status, 'cancelled');
        expect(snapshot.quantityOfVariant('shirt-M'), 15);
        expect(
          snapshot.payments.where((p) => p.isRefund && p.saleId == 'today'),
          hasLength(1),
        );
        expect(snapshot.projectedOperationIds, {'x1'});
        final day = summarizeSnapshot(snapshot, ReportPeriod.day(today));
        expect(day.revenue, 0);
        expect(day.cashIn, 40000, reason: 'l’encaissement reste à sa date');
        expect(fromCentsTest(day.refundsCents), 40000);
      },
    );

    test('coûts historiques conservés après changement du prix d’achat', () {
      final update = BusinessOperations.updateProduct(
        productId: 'shirt',
        fields: {'purchase_price': 9000},
      );
      final snapshot = cache.snapshot(operations: [_op(update)]);
      expect(snapshot.products['shirt']!.purchasePrice, 9000);
      expect(snapshot.sales['today']!.items.single.unitCost, 5000);
      expect(snapshot.balances['shirt-M']!.averageCost, 5000);
      final day = summarizeSnapshot(snapshot, ReportPeriod.day(today));
      expect(day.grossProfit, 15000);
    });
  });

  group('produits, photos et paramètres', () {
    test('taille désactivée : conservée, exclue du total', () {
      final update = BusinessOperations.updateProduct(
        productId: 'shirt',
        fields: const {},
        sizes: const [
          VariantDraft(id: 'shirt-XL', label: 'XL', isActive: false),
          VariantDraft(label: 'XXL'),
        ],
      );
      final snapshot = cache.snapshot(operations: [_op(update)]);
      expect(snapshot.variants['shirt-XL']!.isActive, isFalse);
      expect(snapshot.variantsOf('shirt'), hasLength(5));
      expect(snapshot.quantityOfProduct('shirt'), 23);
    });

    test('photo : en attente, envoyée, en échec', () {
      final photo = BusinessOperations.productPhoto(
        ownerId: ownerId,
        productId: 'shirt',
        photoId: 'p-1',
        extension: 'jpg',
        localPath: '/tmp/p-1.jpg',
        contentType: 'image/jpeg',
      );
      expect(photo.payload['storage_path'], '$ownerId/products/shirt/p-1.jpg');

      var snapshot = cache.snapshot(operations: [_op(photo, id: 'ph')]);
      expect(snapshot.products['shirt']!.localImagePath, '/tmp/p-1.jpg');
      expect(snapshot.photoStatusOf('shirt'), PhotoSyncStatus.pending);

      snapshot = cache.snapshot(
        operations: [_op(photo, id: 'ph', status: SyncQueueStatus.synced)],
      );
      expect(
        snapshot.products['shirt']!.imagePath,
        '$ownerId/products/shirt/p-1.jpg',
      );
      expect(snapshot.products['shirt']!.localImagePath, isNull);

      snapshot = cache.snapshot(
        operations: [_op(photo, id: 'ph', status: SyncQueueStatus.failed)],
      );
      expect(snapshot.photoStatusOf('shirt'), PhotoSyncStatus.failed);
      expect(snapshot.products['shirt']!.localImagePath, isNull);
    });

    test('paramètres modifiés hors ligne', () {
      final update = BusinessOperations.updateSettings(
        ownerId: ownerId,
        changes: {
          'business_name': 'Boutique Awa',
          'phone': '0700000000',
          'allow_negative_stock': true,
          'payment_reminder_days': 10,
        },
      );
      expect(update.entityId, ownerId);
      final settings = cache.snapshot(operations: [_op(update)]).settings;
      expect(settings.businessName, 'Boutique Awa');
      expect(settings.phone, '0700000000');
      expect(settings.allowNegativeStock, isTrue);
      expect(settings.paymentReminderDays, 10);
      expect(settings.syncState, SyncState.pending);
      expect(
        () => BusinessOperations.updateSettings(
          ownerId: ownerId,
          changes: {'owner_id': 'autre'},
        ),
        throwsArgumentError,
      );
    });
  });

  test(
    'hors ligne : commande, livraison et paiement survivent à la fermeture',
    () async {
      final directory = await Directory.systemTemp.createTemp();
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/shop.sqlite');
      var database = AppDatabase.open(file);
      for (final entity in cache.rows.values.expand((rows) => rows)) {
        await database.entityCacheDao.applyServerEntity(entity);
      }
      var repository = DriftShopRepository(
        database: database,
        ownerId: ownerId,
      );
      await repository.submit(
        BusinessOperations.createOrder(
          orderId: 'o-off',
          customerId: 'ali',
          items: const [ItemLine(variantId: 'shirt-M', quantity: 3)],
        ),
      );
      await repository.submit(
        BusinessOperations.deliverOrder(orderId: 'o-off'),
      );
      await repository.submit(
        BusinessOperations.recordPayment(
          documentType: 'sale',
          documentId: 'credit',
          amount: 1000,
        ),
      );
      await database.close();

      // Réouverture de l'application.
      database = AppDatabase.open(file);
      addTearDown(database.close);
      repository = DriftShopRepository(database: database, ownerId: ownerId);
      final snapshot = await repository.load();
      expect(snapshot.waitingOperationCount, 3);
      expect(snapshot.orders['o-off']!.status, 'delivered');
      expect(snapshot.quantityOfVariant('shirt-M'), 7);
      expect(snapshot.sales['credit']!.balanceDue, 10000);
      expect(
        (await database.syncQueueDao.allOperations()).map(
          (o) => o.operationType,
        ),
        ['order.upsert', 'order.deliver', 'payment.record'],
        reason: 'ordre de la file conservé',
      );

      // Construction en arrière-plan (gros historiques) : même résultat.
      final background = await repository.load(inBackground: true);
      expect(background.waitingOperationCount, snapshot.waitingOperationCount);
      expect(background.orders['o-off']!.status, 'delivered');
      expect(background.quantityOfVariant('shirt-M'), 7);
      expect(background.sales['credit']!.balanceDue, 10000);
      expect(background.products.keys, snapshot.products.keys);
      expect(background.variants.keys, snapshot.variants.keys);
      expect(background.movements.length, snapshot.movements.length);
      expect(background.payments.length, snapshot.payments.length);
      expect(background.projectedOperationIds, snapshot.projectedOperationIds);
    },
  );
}

double fromCentsTest(int cents) => cents / 100;

// Le snapshot vide reste utilisable par les écrans sans session.
ShopSnapshot emptySnapshot() => ShopSnapshot.empty;
