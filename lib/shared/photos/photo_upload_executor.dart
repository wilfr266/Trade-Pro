import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/sync_operation.dart';
import '../services/synchronization_service.dart';
import 'photo_store.dart';

/// Étend l'exécuteur existant pour les opérations `product.photo`, sans
/// seconde file : 1. envoi du fichier au chemin fixé par l'opération
/// (nouvel essai = même fichier remplacé) ; 2. enregistrement du chemin par la
/// RPC idempotente `product.upsert` ; 3. copie en cache local après
/// confirmation, puis suppression du fichier en attente et de l'ancienne photo.
class PhotoUploadExecutor implements SyncOperationExecutor {
  PhotoUploadExecutor(this._inner, this._store, this._remote);

  final SyncOperationExecutor _inner;
  final PhotoStore _store;
  final PhotoRemote _remote;

  @override
  Future<SyncExecutionResult> execute(SyncOperation operation) async {
    if (operation.operationType != 'product.photo') {
      return _inner.execute(operation);
    }
    final payload = operation.payload;
    final localPath = payload['local_path'];
    final storagePath = payload['storage_path'];
    final contentType = payload['content_type'];
    if (localPath is! String ||
        storagePath is! String ||
        contentType is! String ||
        operation.ownerId == null ||
        !storagePath.startsWith('${operation.ownerId}/products/')) {
      throw const SyncPermanentFailure('photo_operation_invalid');
    }
    final file = File(localPath);
    if (!await file.exists()) {
      throw const SyncPermanentFailure('photo_file_missing');
    }
    final bytes = await file.readAsBytes();
    try {
      await _remote.upload(storagePath, bytes, contentType);
    } on StorageException catch (error) {
      final status = int.tryParse('${error.statusCode}');
      if (status != null && const {400, 403, 413, 415}.contains(status)) {
        throw SyncPermanentFailure('photo_upload_$status');
      }
      rethrow;
    }

    final result = await _inner.execute(
      SyncOperation(
        ownerId: operation.ownerId,
        operationId: operation.operationId,
        entityType: 'product',
        entityId: operation.entityId,
        operationType: 'product.upsert',
        payload: {'image_path': storagePath},
        status: operation.status,
        attempts: operation.attempts,
        clientUpdatedAt: operation.clientUpdatedAt,
        createdAt: operation.createdAt,
        updatedAt: operation.updatedAt,
        serverVersion: operation.serverVersion,
      ),
    );

    if (result is SyncAccepted) {
      await _store.writeCache(storagePath, bytes);
      try {
        await file.delete();
      } on FileSystemException {
        // Le fichier en attente n'est plus utilisé ; sa suppression est facultative.
      }
      final previous = payload['previous_path'];
      if (previous is String &&
          previous.isNotEmpty &&
          previous != storagePath) {
        try {
          await _remote.remove(previous);
        } catch (_) {
          // Ancienne photo orpheline : sans effet sur les données (documenté).
        }
      }
    }
    return result;
  }
}
