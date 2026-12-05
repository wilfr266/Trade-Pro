import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/shared/models/cached_entity.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/photos/photo_store.dart';
import 'package:gestion_stock/shared/providers/photo_providers.dart';
import 'package:gestion_stock/shared/providers/session_provider.dart';
import 'package:gestion_stock/shared/repositories/shop_repository.dart';
import 'package:gestion_stock/shared/services/cache_pull_service.dart';
import 'package:gestion_stock/shared/services/connectivity_service.dart';
import 'package:gestion_stock/shared/services/local_data_cleaner.dart';
import 'package:gestion_stock/shared/services/synchronization_service.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';

/// Tome 7 — isolation des commerçants sur un même appareil : cache, file
/// d'opérations, synchronisation, déconnexion et photos.
void main() {
  const a = 'owner-a';
  const b = 'owner-b';
  late AppDatabase database;

  setUp(() => database = AppDatabase.inMemory());
  tearDown(() => database.close());

  Future<void> cache(
    String owner,
    CacheEntityKind kind,
    Map<String, Object?> row,
  ) => database.entityCacheDao.applyServerEntity(
    CachedEntity(
      ownerId: owner,
      entityType: kind.name,
      entityId: '${row['id']}',
      serverVersion: '1',
      serverUpdatedAt: DateTime.utc(2026, 11, 20),
      payload: row,
    ),
  );

  /// Boutique confirmée d'un commerçant : produit, stock, client, dépense.
  Future<void> shopOf(String owner, String prefix) async {
    await cache(owner, CacheEntityKind.product, {
      'id': '$prefix-product',
      'name': 'Produit $prefix',
      'purchase_price': 1000,
      'selling_price': 2000,
      'is_active': true,
    });
    await cache(owner, CacheEntityKind.productVariant, {
      'id': '$prefix-variant',
      'product_id': '$prefix-product',
      'label': 'Standard',
      'is_default': true,
      'is_active': true,
    });
    await cache(owner, CacheEntityKind.stockBalance, {
      'id': 'balance-$prefix',
      'variant_id': '$prefix-variant',
      'product_id': '$prefix-product',
      'quantity': 10,
      'average_cost': 1000,
    });
    await cache(owner, CacheEntityKind.customer, {
      'id': '$prefix-customer',
      'name': 'Client $prefix',
      'is_active': true,
    });
  }

  DriftShopRepository repo(String owner) =>
      DriftShopRepository(database: database, ownerId: owner);

  test('même appareil : B ne voit ni les données ni les opérations de A, '
      'puis seules celles de A partent sous son identité', () async {
    await shopOf(a, 'a');
    await shopOf(b, 'b');
    // A travaille hors ligne : vente, dépense, nouveau produit.
    await repo(a).submit(
      BusinessOperations.sale(
        items: [const ItemLine(variantId: 'a-variant', quantity: 2)],
        payments: [const PaymentLine(amount: 4000)],
      ),
    );
    await repo(
      a,
    ).submit(BusinessOperations.expense(label: 'Taxi A', amount: 500));
    await repo(a).submit(
      BusinessOperations.createProduct(
        name: 'Nouveau A',
        standardOpeningQuantity: 3,
      ),
    );

    // B se connecte sur le même appareil.
    final seenByB = await repo(b).load();
    expect(seenByB.products.keys, ['b-product']);
    expect(seenByB.customers.keys, ['b-customer']);
    expect(seenByB.sales, isEmpty);
    expect(seenByB.expenses, isEmpty);
    expect(seenByB.movements, isEmpty);
    expect(seenByB.operations, isEmpty);
    expect(seenByB.quantityOfVariant('a-variant'), 0);

    // La synchronisation de B n'envoie rien de A.
    final sentByB = <SyncOperation>[];
    await SynchronizationService(
      b,
      database.syncQueueDao,
      _Online(),
      _Executor((op) {
        sentByB.add(op);
        return SyncAccepted(op.operationId, serverVersion: 'v');
      }),
    ).synchronizePending();
    expect(sentByB, isEmpty);
    expect(
      (await database.syncQueueDao.operationsForOwner(
        a,
      )).every((op) => op.status == SyncQueueStatus.pending),
      isTrue,
    );

    // A se reconnecte : ses 3 opérations, et seulement elles, partent.
    final sentByA = <SyncOperation>[];
    await SynchronizationService(
      a,
      database.syncQueueDao,
      _Online(),
      _Executor((op) {
        sentByA.add(op);
        return SyncAccepted(op.operationId, serverVersion: 'v');
      }),
    ).synchronizePending();
    expect(sentByA, hasLength(3));
    expect(sentByA.every((op) => op.ownerId == a), isTrue);

    // A voit toujours ses données, jamais celles de B.
    final seenByA = await repo(a).load();
    expect(seenByA.products.containsKey('b-product'), isFalse);
    expect(seenByA.customers.keys, ['a-customer']);
  });

  test('déconnexion de A : son cache est effacé, ses opérations en attente '
      'conservées, rien de B n\'est touché', () async {
    await shopOf(a, 'a');
    await shopOf(b, 'b');
    await repo(
      a,
    ).submit(BusinessOperations.expense(label: 'Taxi A', amount: 500));

    final cleanup = await LocalDataCleaner(database: database).clearOwner(a);
    expect(cleanup.keptOperations, 1);

    final afterA = await repo(a).load();
    expect(afterA.products, isEmpty, reason: 'cache de A effacé');
    expect(afterA.operations, hasLength(1), reason: 'file de A conservée');
    final afterB = await repo(b).load();
    expect(afterB.products.keys, ['b-product'], reason: 'B intact');
  });

  test('session changée pendant l’envoi : rien n’est envoyé sous une autre '
      'identité, l’opération reste en attente chez son propriétaire', () async {
    await repo(
      a,
    ).submit(BusinessOperations.expense(label: 'Taxi A', amount: 500));
    await repo(
      a,
    ).submit(BusinessOperations.expense(label: 'Loyer A', amount: 9000));
    var calls = 0;
    final report = await SynchronizationService(
      a,
      database.syncQueueDao,
      _Online(),
      _Executor((op) {
        calls++;
        // Ce que fait l'exécuteur réel quand le compte connecté n'est pas A.
        throw const SyncSessionMismatch();
      }),
    ).synchronizePending();

    expect(calls, 1, reason: 'l’envoi s’arrête au premier refus');
    expect(report.failureCode, 'session_changed');
    final queue = await database.syncQueueDao.operationsForOwner(a);
    expect(queue.every((op) => op.status == SyncQueueStatus.pending), isTrue);
    expect(queue.every((op) => op.syncedAt == null), isTrue);
  });

  group('photos', () {
    test('seul le dossier du compte actif est accepté', () {
      expect(isOwnPhotoPath('owner-a/products/p/1.jpg', a), isTrue);
      expect(isOwnPhotoPath('owner-b/products/p/1.jpg', a), isFalse);
      expect(isOwnPhotoPath('owner-a/../owner-b/p.jpg', a), isFalse);
      expect(isOwnPhotoPath('owner-a-evil/p.jpg', a), isFalse);
      expect(isOwnPhotoPath('owner-a/products/p/1.jpg', null), isFalse);
    });

    test('la photo d’un autre commerçant n’est ni lue en cache ni '
        'téléchargée', () async {
      final store = _MemoryStore();
      final remote = _CountingRemote();
      await store.writeCache('owner-b/products/p/1.jpg', Uint8List(4));
      final container = ProviderContainer(
        overrides: [
          photoStoreProvider.overrideWith((ref) async => store),
          photoRemoteProvider.overrideWithValue(remote),
          sessionProvider.overrideWithValue(
            const SessionInfo(SessionStatus.signedIn, ownerId: a),
          ),
        ],
      );
      addTearDown(container.dispose);
      final result = await container.read(
        productPhotoProvider('owner-b/products/p/1.jpg').future,
      );
      expect(result, isA<PhotoUnavailable>());
      expect(remote.downloads, 0);
    });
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

class _CountingRemote implements PhotoRemote {
  int downloads = 0;

  @override
  Future<Uint8List> download(String path) async {
    downloads++;
    return Uint8List(4);
  }

  @override
  Future<void> remove(String path) async {}

  @override
  Future<void> upload(String path, Uint8List bytes, String contentType) async {}
}

/// Magasin de photos dont le cache est en mémoire (aucun fichier).
class _MemoryStore implements PhotoStore {
  final _files = <String, Uint8List>{};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<void> writeCache(String storagePath, Uint8List bytes) async =>
      _files[storagePath] = bytes;
}
