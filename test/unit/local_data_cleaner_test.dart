import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/shared/models/cached_entity.dart';
import 'package:gestion_stock/shared/photos/photo_store.dart';
import 'package:gestion_stock/shared/providers/auth_service_provider.dart';
import 'package:gestion_stock/shared/services/auth_service.dart';
import 'package:gestion_stock/shared/services/local_data_cleaner.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';

import '../helpers/pump_app.dart';
import '../helpers/shop_fixtures.dart';

CachedEntity _row(String owner, String id) => CachedEntity(
  ownerId: owner,
  entityType: 'product',
  entityId: id,
  serverVersion: '1',
  serverUpdatedAt: DateTime.utc(2026, 11, 19),
  payload: {'id': id, 'name': 'Produit $id'},
);

class _RecordingCleaner extends LocalDataCleaner {
  _RecordingCleaner(AppDatabase database) : super(database: database);

  final cleared = <String>[];

  @override
  Future<LocalCleanup> clearOwner(String ownerId) async {
    cleared.add(ownerId);
    return const LocalCleanup(cacheRows: 0, keptOperations: 0);
  }
}

class _Auth implements AuthActions {
  bool fail = false;
  int signOuts = 0;

  @override
  Future<void> signOut() async {
    signOuts++;
    if (fail) throw const AuthServiceException('Connexion internet requise.');
  }

  @override
  Future<void> signIn({
    required String email,
    required String password,
  }) async {}

  @override
  Future<SignUpOutcome> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async => SignUpOutcome.signedIn;

  @override
  Future<void> requestPasswordReset(String email) async {}

  @override
  Future<void> updatePassword(String password) async {}
}

void main() {
  setUpAll(initTestLocale);

  test(
    'déconnexion : cache et photos effacés, file et photos en attente conservées',
    () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final directory = await Directory.systemTemp.createTemp();
      addTearDown(() => directory.delete(recursive: true));
      final photos = PhotoStore(directory);

      await database.entityCacheDao.applyServerEntity(_row('owner-1', 'p1'));
      await database.entityCacheDao.applyServerEntity(_row('owner-1', 'p2'));
      await database.entityCacheDao.applyServerEntity(_row('owner-2', 'p3'));
      await database.entityCacheDao.commitPageCursor(
        ownerId: 'owner-1',
        entityType: 'product',
        cursor: 'c',
        completedAt: DateTime.utc(2026, 11, 19),
      );
      final pendingId = await database.syncQueueDao.enqueueOperation(
        'owner-1',
        BusinessOperations.expense(label: 'Taxi', amount: 2000),
      );
      await photos.writeCache(
        'owner-1/products/p1/a.jpg',
        Uint8List.fromList([1]),
      );
      final pendingPhoto = await photos.savePending(
        'ph',
        'jpg',
        Uint8List.fromList([2]),
      );
      var mirrorCleared = false;

      final cleanup = await LocalDataCleaner(
        database: database,
        photoStore: photos,
        clearMirror: () async => mirrorCleared = true,
      ).clearOwner('owner-1');

      expect(cleanup.cacheRows, 2);
      expect(cleanup.keptOperations, 1);
      expect(
        await database.entityCacheDao.listByType('owner-1', 'product'),
        isEmpty,
      );
      expect(
        await database.entityCacheDao.cursorFor('owner-1', 'product'),
        isNull,
      );
      expect(
        (await database.entityCacheDao.listByType(
          'owner-2',
          'product',
        )).single.entityId,
        'p3',
        reason: 'un autre compte n’est pas touché',
      );
      expect(
        (await database.syncQueueDao.findById(pendingId))?.operationType,
        'expense.record',
      );
      expect(await photos.readCached('owner-1/products/p1/a.jpg'), isNull);
      expect(
        await pendingPhoto.exists(),
        isTrue,
        reason: 'photo en attente d’envoi conservée',
      );
      expect(mirrorCleared, isTrue);
    },
  );

  testWidgets('nettoyage seulement après une déconnexion réussie', (
    tester,
  ) async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final cleaner = _RecordingCleaner(database);
    final auth = _Auth()..fail = true;
    await pumpShopApp(
      tester,
      path: '/parametres',
      snapshot: demoShop().snapshot(),
      overrides: [
        authServiceProvider.overrideWithValue(auth),
        localDataCleanerProvider.overrideWith((ref) async => cleaner),
      ],
    );

    Future<void> signOut() async {
      await tester.ensureVisible(find.byKey(const ValueKey('sign-out')));
      await tester.tap(find.byKey(const ValueKey('sign-out')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('retéléchargées à la prochaine connexion'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Se déconnecter'));
      await tester.pumpAndSettle();
    }

    await signOut();
    expect(auth.signOuts, 1);
    expect(
      cleaner.cleared,
      isEmpty,
      reason: 'déconnexion refusée : rien effacé',
    );
    expect(find.text('Connexion internet requise.'), findsOneWidget);

    auth.fail = false;
    await signOut();
    expect(cleaner.cleared, [ownerId]);
  });
}
