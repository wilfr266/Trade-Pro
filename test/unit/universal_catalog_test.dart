import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/utils/formatters.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/features/reports/application/snapshot_financials.dart';
import 'package:gestion_stock/features/reports/domain/report_period.dart';
import 'package:gestion_stock/features/stock/application/stock_catalog.dart';
import 'package:gestion_stock/features/stock/presentation/product_form_page.dart';
import 'package:gestion_stock/shared/models/shop_models.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/repositories/shop_repository.dart';
import 'package:gestion_stock/shared/services/connectivity_service.dart';
import 'package:gestion_stock/shared/services/synchronization_service.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';

import '../helpers/pump_app.dart';
import '../helpers/shop_fixtures.dart';

/// Catalogue universel : plusieurs secteurs de commerce, sans spécialité
/// imposée. Chaque opération passe par la projection locale (hors ligne).
void main() {
  setUpAll(initTestLocale);

  var clock = 0;
  SyncOperation queued(PendingOperation op, {String owner = ownerId}) {
    final at = DateTime.utc(2026, 11, 25, 8).add(Duration(seconds: clock++));
    return SyncOperation(
      ownerId: owner,
      operationId: 'op-${op.entityId}-${op.operationType}-$clock',
      entityType: op.entityType,
      entityId: op.entityId,
      operationType: op.operationType,
      payload: op.payload,
      status: SyncQueueStatus.pending,
      attempts: 0,
      clientUpdatedAt: at,
      createdAt: at,
      updatedAt: at,
    );
  }

  String qty(ProductStockRow row) =>
      quantityWithUnit(row.totalQuantity, row.unit, AppFormat.quantity);

  group('A. dépôt de boissons', () {
    test('unité, catégorie, stock initial, vente en bouteilles', () {
      final bottle = BusinessOperations.upsertUnit(
        name: 'Bouteille',
        abbreviation: 'btl',
        decimalPlaces: 0,
      );
      final drinks = BusinessOperations.upsertCategory(name: 'Eaux');
      final water = BusinessOperations.createProduct(
        name: 'Eau minérale 1,5 L',
        categoryId: drinks.entityId,
        unitId: bottle.entityId,
        brand: 'Awa',
        purchasePrice: 250,
        sellingPrice: 400,
        standardOpeningQuantity: 120,
      );
      final variantId =
          ((water.payload['variants']! as List).single as Map)['id']! as String;
      final sale = BusinessOperations.sale(
        items: [ItemLine(variantId: variantId, quantity: 5)],
        payments: [const PaymentLine(amount: 2000)],
        saleDate: DateTime(2026, 11, 25, 10),
      );
      final snapshot = CacheFixture().snapshot(
        operations: [
          for (final op in [bottle, drinks, water, sale]) queued(op),
        ],
      );

      expect(snapshot.activeCategories.map((c) => c.name), ['Eaux']);
      expect(snapshot.unitOf(water.entityId)?.abbreviation, 'btl');
      final row = productRow(snapshot, snapshot.products[water.entityId]!);
      expect(qty(row), '115 btl', reason: '120 − 5 bouteilles');
      expect(row.hasSizes, isFalse, reason: 'produit simple, sans variante');
      expect(row.stockValue, 115 * 250);
      expect(
        stockRows(snapshot, query: 'awa').single.product.id,
        water.entityId,
        reason: 'recherche par marque',
      );
      expect(
        stockRows(snapshot, categoryId: drinks.entityId).single.product.name,
        'Eau minérale 1,5 L',
      );
      final day = summarizeSnapshot(
        snapshot,
        ReportPeriod.day(DateTime(2026, 11, 25)),
      );
      expect(day.revenue, 2000);
      expect(day.costOfGoodsSold, 1250);
      expect(day.grossProfit, 750);
      final history = snapshot.movements.where(
        (m) => m.productId == water.entityId,
      );
      expect(history.map((m) => m.type).toSet(), {'opening_balance', 'sale'});
    });

    test('pack et carton : unités distinctes par produit', () {
      final pack = BusinessOperations.upsertUnit(
        name: 'Pack',
        abbreviation: 'pack',
      );
      final carton = BusinessOperations.upsertUnit(
        name: 'Carton',
        abbreviation: 'ctn',
      );
      final juicePack = BusinessOperations.createProduct(
        name: 'Pack jus 6 × 33 cl',
        unitId: pack.entityId,
        standardOpeningQuantity: 10,
      );
      final juiceCarton = BusinessOperations.createProduct(
        name: 'Carton de jus 12 × 1 L',
        unitId: carton.entityId,
        standardOpeningQuantity: 4,
      );
      final snapshot = CacheFixture().snapshot(
        operations: [
          for (final op in [pack, carton, juicePack, juiceCarton]) queued(op),
        ],
      );
      final rows = {
        for (final r in stockRows(snapshot)) r.product.name: qty(r),
      };
      expect(rows, {
        'Carton de jus 12 × 1 L': '4 ctn',
        'Pack jus 6 × 33 cl': '10 pack',
      });
    });
  });

  group('B. quincaillerie', () {
    test('câble au mètre : quantités décimales, vente de 12,25 m', () {
      final cable = BusinessOperations.createProduct(
        name: 'Câble électrique 2,5 mm²',
        unitId: 'meter',
        purchasePrice: 300,
        sellingPrice: 600,
        standardOpeningQuantity: 100.5,
      );
      final variantId =
          ((cable.payload['variants']! as List).single as Map)['id']! as String;
      final fixture = CacheFixture()..unit('meter', 'Mètre', 'm', decimals: 2);
      final snapshot = fixture.snapshot(
        operations: [
          queued(cable),
          queued(
            BusinessOperations.sale(
              items: [ItemLine(variantId: variantId, quantity: 12.25)],
              payments: [const PaymentLine(amount: 7350)],
            ),
          ),
        ],
      );
      final row = productRow(snapshot, snapshot.products[cable.entityId]!);
      expect(qty(row), '88,25 m');
    });

    test('précision de saisie selon l’unité', () {
      expect(
        validateOpeningQuantity('2,5', decimals: 0),
        'Quantité entière attendue pour cette unité.',
      );
      expect(
        validateOpeningQuantity('40', decimals: 0),
        isNull,
        reason: 'sacs de ciment',
      );
      expect(validateOpeningQuantity('2,25', decimals: 2), isNull);
      expect(
        validateOpeningQuantity('2,255', decimals: 2),
        '2 décimales au maximum.',
      );
      expect(
        () => BusinessOperations.upsertUnit(name: 'X', decimalPlaces: 4),
        throwsArgumentError,
      );
    });
  });

  group('C. électroménager', () {
    test('caractéristiques facultatives, modification partielle', () {
      final fridge = BusinessOperations.createProduct(
        name: 'Réfrigérateur 300 L',
        sku: 'REF-300',
        brand: 'Nasco',
        sellingPrice: 250000,
        attributes: const [
          ProductAttribute('Garantie', '12 mois'),
          ProductAttribute('Capacité', '300 L'),
        ],
        standardOpeningQuantity: 3,
      );
      expect(fridge.payload['attributes'], [
        {'label': 'Garantie', 'value': '12 mois'},
        {'label': 'Capacité', 'value': '300 L'},
      ]);
      final priceOnly = BusinessOperations.updateProduct(
        productId: fridge.entityId,
        fields: const {'selling_price': 245000},
      );
      final snapshot = CacheFixture().snapshot(
        operations: [queued(fridge), queued(priceOnly)],
      );
      final product = snapshot.products[fridge.entityId]!;
      expect(product.sellingPrice, 245000);
      expect(product.brand, 'Nasco', reason: 'clé absente = inchangée');
      expect(product.attributes.map((a) => '${a.label}: ${a.value}'), [
        'Garantie: 12 mois',
        'Capacité: 300 L',
      ]);
      expect(stockRows(snapshot, query: 'ref-300'), hasLength(1));
    });

    test(
      'un produit simple n’exige ni variante, ni unité, ni caractéristique',
      () {
        final fan = BusinessOperations.createProduct(
          name: 'Ventilateur',
          standardOpeningQuantity: 2,
        );
        expect(fan.payload.containsKey('unit_id'), isFalse);
        expect(fan.payload.containsKey('attributes'), isFalse);
        expect(fan.payload.containsKey('brand'), isFalse);
        final snapshot = CacheFixture().snapshot(operations: [queued(fan)]);
        expect(
          qty(productRow(snapshot, snapshot.products[fan.entityId]!)),
          '2',
        );
      },
    );
  });

  group('D. boutique de vêtements', () {
    test('tailles et stock par variante inchangés', () {
      final snapshot = demoShop().snapshot();
      final shirt = productRow(snapshot, snapshot.products['shirt']!);
      expect(shirt.hasSizes, isTrue);
      expect(shirt.variants.map((v) => v.variant.label), ['S', 'M', 'L', 'XL']);
      expect(
        shirt.unit,
        isNull,
        reason: 'aucune unité imposée aux produits existants',
      );
      final dress = BusinessOperations.createProduct(
        name: 'Robe',
        sizes: [
          for (final (label, q) in [('S', 5), ('M', 10)])
            VariantDraft(label: label, openingQuantity: q),
        ],
      );
      final next = CacheFixture().snapshot(operations: [queued(dress)]);
      expect(next.quantityOfProduct(dress.entityId), 15);
    });
  });

  group('E/F. isolation et hors ligne', () {
    late Directory directory;
    setUp(
      () async =>
          directory = await Directory.systemTemp.createTemp('universal'),
    );
    tearDown(() => directory.delete(recursive: true));

    test(
      'catégories, unités et produits restent dans l’espace de leur '
      'commerçant, persistent au redémarrage et partent dans l’ordre',
      () async {
        final file = File('${directory.path}/shop.sqlite');
        var database = AppDatabase.open(file);
        final repoA = DriftShopRepository(
          database: database,
          ownerId: 'owner-a',
        );
        final unit = BusinessOperations.upsertUnit(
          name: 'Sac',
          abbreviation: 'sac',
        );
        final category = BusinessOperations.upsertCategory(name: 'Ciment');
        final cement = BusinessOperations.createProduct(
          name: 'Ciment 50 kg',
          unitId: unit.entityId,
          categoryId: category.entityId,
          standardOpeningQuantity: 40,
        );
        for (final op in [unit, category, cement]) {
          await repoA.submit(op);
        }
        await DriftShopRepository(
          database: database,
          ownerId: 'owner-b',
        ).submit(BusinessOperations.upsertCategory(name: 'Téléphones'));
        await database.close();

        // Redémarrage de l'application.
        database = AppDatabase.open(file);
        addTearDown(database.close);
        final a = await DriftShopRepository(
          database: database,
          ownerId: 'owner-a',
        ).load();
        final b = await DriftShopRepository(
          database: database,
          ownerId: 'owner-b',
        ).load();
        expect(a.activeCategories.map((c) => c.name), ['Ciment']);
        expect(a.activeUnits.map((u) => u.name), ['Sac']);
        expect(qty(productRow(a, a.products[cement.entityId]!)), '40 sac');
        expect(b.activeCategories.map((c) => c.name), ['Téléphones']);
        expect(b.units, isEmpty);
        expect(b.products, isEmpty);

        // Reconnexion de A : unité et catégorie partent avant le produit.
        final sent = <String>[];
        await SynchronizationService(
          'owner-a',
          database.syncQueueDao,
          _Online(),
          _Executor((op) {
            sent.add(op.operationType);
            return SyncAccepted(op.operationId, serverVersion: 'v');
          }),
        ).synchronizePending();
        expect(sent, ['unit.upsert', 'category.upsert', 'product.create']);
      },
    );
  });
}

class _Online implements NetworkMonitor {
  @override
  Future<bool> hasNetworkInterface() async => true;

  @override
  Stream<bool> get availabilityChanges => const Stream<bool>.empty();
}

class _Executor implements SyncOperationExecutor {
  _Executor(this.handler);

  final SyncExecutionResult Function(SyncOperation operation) handler;

  @override
  Future<SyncExecutionResult> execute(SyncOperation operation) async =>
      handler(operation);
}
