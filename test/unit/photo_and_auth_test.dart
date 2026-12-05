import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/features/auth/domain/auth_validators.dart';
import 'package:gestion_stock/routing/app_router.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/photos/photo_store.dart';
import 'package:gestion_stock/shared/photos/photo_upload_executor.dart';
import 'package:gestion_stock/shared/providers/photo_providers.dart';
import 'package:gestion_stock/shared/providers/session_provider.dart';
import 'package:gestion_stock/shared/services/auth_service.dart';
import 'package:gestion_stock/shared/services/synchronization_service.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeRemote implements PhotoRemote {
  final uploads = <String>[];
  final removed = <String>[];
  Object? failWith;

  @override
  Future<void> upload(String path, Uint8List bytes, String contentType) async {
    if (failWith != null) throw failWith!;
    uploads.add(path);
  }

  @override
  Future<Uint8List> download(String path) async => Uint8List(0);

  @override
  Future<void> remove(String path) async => removed.add(path);
}

class _RecordingRpc implements SyncOperationExecutor {
  final received = <SyncOperation>[];
  bool accept = true;

  @override
  Future<SyncExecutionResult> execute(SyncOperation operation) async {
    received.add(operation);
    return accept
        ? SyncAccepted(operation.operationId, serverVersion: 'v1')
        : SyncConflict(operation.operationId, conflictCode: 'version_conflict');
  }
}

SyncOperation _photoOperation(String localPath, {String? storagePath}) {
  final pending = BusinessOperations.productPhoto(
    ownerId: 'owner-1',
    productId: 'shirt',
    photoId: 'photo-1',
    extension: 'jpg',
    localPath: localPath,
    contentType: 'image/jpeg',
    previousPath: 'owner-1/products/shirt/old.jpg',
  );
  final now = DateTime.utc(2026, 11, 19);
  return SyncOperation(
    ownerId: 'owner-1',
    operationId: 'op-photo',
    entityType: pending.entityType,
    entityId: pending.entityId,
    operationType: pending.operationType,
    payload: {...pending.payload, 'storage_path': ?storagePath},
    status: SyncQueueStatus.processing,
    attempts: 1,
    clientUpdatedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('envoi des photos', () {
    late Directory directory;
    late PhotoStore store;
    late _FakeRemote remote;
    late _RecordingRpc rpc;
    late PhotoUploadExecutor executor;
    late File pending;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp();
      store = PhotoStore(directory);
      remote = _FakeRemote();
      rpc = _RecordingRpc();
      executor = PhotoUploadExecutor(rpc, store, remote);
      pending = await store.savePending(
        'photo-1',
        'jpg',
        Uint8List.fromList([1, 2, 3]),
      );
    });

    tearDown(() => directory.delete(recursive: true));

    test(
      'envoi, enregistrement du chemin par la RPC, cache puis nettoyage',
      () async {
        final result = await executor.execute(_photoOperation(pending.path));

        expect(result, isA<SyncAccepted>());
        expect(remote.uploads, ['owner-1/products/shirt/photo-1.jpg']);
        final rpcCall = rpc.received.single;
        expect(
          rpcCall.operationId,
          'op-photo',
          reason: 'même clé d’idempotence',
        );
        expect(rpcCall.operationType, 'product.upsert');
        expect(rpcCall.payload, {
          'image_path': 'owner-1/products/shirt/photo-1.jpg',
        });
        expect(
          await store.readCached('owner-1/products/shirt/photo-1.jpg'),
          [1, 2, 3],
          reason: 'consultable hors ligne',
        );
        expect(await pending.exists(), isFalse);
        expect(remote.removed, ['owner-1/products/shirt/old.jpg']);
      },
    );

    test('un nouvel essai remplace le même fichier (pas de doublon)', () async {
      rpc.accept = false;
      await executor.execute(_photoOperation(pending.path));
      await executor.execute(_photoOperation(pending.path));
      expect(remote.uploads.toSet(), {'owner-1/products/shirt/photo-1.jpg'});
      expect(
        await pending.exists(),
        isTrue,
        reason: 'non confirmée : fichier gardé',
      );
      expect(remote.removed, isEmpty);
    });

    test('erreur réseau : nouvel essai possible, fichier conservé', () async {
      remote.failWith = const SocketException('hors ligne');
      await expectLater(
        executor.execute(_photoOperation(pending.path)),
        throwsA(isA<SocketException>()),
      );
      expect(rpc.received, isEmpty);
      expect(await pending.exists(), isTrue);
    });

    test('fichier refusé par le stockage : échec définitif', () async {
      remote.failWith = const StorageException('trop gros', statusCode: '413');
      await expectLater(
        executor.execute(_photoOperation(pending.path)),
        throwsA(
          isA<SyncPermanentFailure>().having(
            (e) => e.safeCode,
            'code',
            'photo_upload_413',
          ),
        ),
      );
    });

    test('fichier absent ou chemin d’un autre propriétaire : refus', () async {
      await expectLater(
        executor.execute(_photoOperation('${directory.path}/absent.jpg')),
        throwsA(isA<SyncPermanentFailure>()),
      );
      await expectLater(
        executor.execute(
          _photoOperation(
            pending.path,
            storagePath: 'autre/products/shirt/x.jpg',
          ),
        ),
        throwsA(
          isA<SyncPermanentFailure>().having(
            (e) => e.safeCode,
            'code',
            'photo_operation_invalid',
          ),
        ),
      );
      expect(remote.uploads, isEmpty);
    });

    test('les autres opérations passent sans changement', () async {
      final now = DateTime.utc(2026, 11, 19);
      final sale = SyncOperation(
        ownerId: 'owner-1',
        operationId: 'op-sale',
        entityType: 'sale',
        entityId: 's1',
        operationType: 'sale.post',
        payload: const {'items': []},
        status: SyncQueueStatus.processing,
        attempts: 1,
        clientUpdatedAt: now,
        createdAt: now,
        updatedAt: now,
      );
      await executor.execute(sale);
      expect(rpc.received.single.operationType, 'sale.post');
      expect(remote.uploads, isEmpty);
    });

    test('contrôle du format et de la taille', () {
      expect(validatePhoto(Uint8List(10), 'JPEG').extension, 'jpg');
      expect(validatePhoto(Uint8List(10), 'png').extension, 'png');
      expect(
        () => validatePhoto(Uint8List(10), 'gif'),
        throwsA(isA<PhotoRejected>()),
      );
      expect(
        () => validatePhoto(Uint8List(maxPhotoBytes + 1), 'jpg'),
        throwsA(isA<PhotoRejected>()),
      );
      expect(
        () => validatePhoto(Uint8List(0), 'jpg'),
        throwsA(isA<PhotoRejected>()),
      );
    });
  });

  group('authentification', () {
    test('validation des champs', () {
      expect(AuthValidators.email('boutique@exemple.ci'), isNull);
      expect(AuthValidators.email('boutique@'), isNotNull);
      expect(AuthValidators.email(''), isNotNull);
      expect(AuthValidators.password('court1'), 'Au moins 8 caractères.');
      expect(AuthValidators.password('motdepasse'), isNotNull);
      expect(AuthValidators.password('12345678'), isNotNull);
      expect(AuthValidators.password('boutique2026'), isNull);
      expect(
        AuthValidators.confirmation('a', 'b'),
        'Les mots de passe ne correspondent pas.',
      );
      expect(
        AuthValidators.confirmation('boutique2026', 'boutique2026'),
        isNull,
      );
      expect(AuthValidators.fullName(' '), isNotNull);
    });

    test('messages d’erreur Supabase en français', () {
      expect(
        authErrorMessage('invalid_credentials', 'x'),
        contains('incorrect'),
      );
      expect(
        authErrorMessage('email_not_confirmed', 'x'),
        contains('non confirmée'),
      );
      expect(
        authErrorMessage('user_already_exists', 'x'),
        contains('existe déjà'),
      );
      expect(
        authErrorMessage('session_expired', 'x'),
        contains('Session expirée'),
      );
      expect(authErrorMessage('inconnu', 'par défaut'), 'par défaut');
    });

    test('redirections : écrans publics, récupération, session expirée', () {
      for (final path in [
        '/connexion',
        '/inscription',
        '/mot-de-passe-oublie',
      ]) {
        expect(sessionRedirect(SessionStatus.signedOut, path), isNull);
        expect(sessionRedirect(SessionStatus.signedIn, path), '/');
      }
      // Session expirée : Supabase déconnecte, l'utilisateur revient à la connexion.
      expect(sessionRedirect(SessionStatus.signedOut, '/ventes'), '/connexion');
      expect(
        sessionRedirect(SessionStatus.passwordRecovery, '/'),
        '/mot-de-passe/nouveau',
      );
      expect(
        sessionRedirect(
          SessionStatus.passwordRecovery,
          '/mot-de-passe/nouveau',
        ),
        isNull,
      );
      expect(
        sessionRedirect(SessionStatus.signedIn, '/mot-de-passe/nouveau'),
        '/',
      );
    });
  });
}
