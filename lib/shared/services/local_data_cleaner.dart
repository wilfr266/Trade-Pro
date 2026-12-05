import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/app_database.dart';
import '../photos/photo_store.dart';
import '../providers/database_provider.dart';
import '../providers/photo_providers.dart';
import '../providers/powersync_providers.dart';

/// Résultat d'un nettoyage après déconnexion volontaire.
class LocalCleanup {
  const LocalCleanup({required this.cacheRows, required this.keptOperations});

  final int cacheRows;

  /// Opérations non synchronisées conservées pour la prochaine connexion.
  final int keptOperations;
}

/// Efface les données consultables d'un compte après une déconnexion
/// VOLONTAIRE : cache Drift, photos en cache, miroir PowerSync. Tout est
/// retéléchargeable depuis le serveur. Ne supprime JAMAIS la file
/// d'opérations ni les photos en attente d'envoi.
class LocalDataCleaner {
  LocalDataCleaner({required this.database, this.photoStore, this.clearMirror});

  final AppDatabase database;
  final PhotoStore? photoStore;
  final Future<void> Function()? clearMirror;

  Future<LocalCleanup> clearOwner(String ownerId) async {
    final rows = await database.entityCacheDao.deleteOwnerCache(ownerId);
    try {
      await photoStore?.clearCache();
    } catch (_) {
      // Un fichier verrouillé n'empêche pas la déconnexion.
    }
    try {
      await clearMirror?.call();
    } catch (_) {
      // Miroir facultatif : son état est journalisé par ses diagnostics.
    }
    final kept = (await database.syncQueueDao.operationsForOwner(
      ownerId,
    )).where((o) => o.syncedAt == null).length;
    return LocalCleanup(cacheRows: rows, keptOperations: kept);
  }
}

final localDataCleanerProvider = FutureProvider<LocalDataCleaner>((ref) async {
  final database = await ref.watch(appDatabaseProvider.future);
  PhotoStore? photos;
  try {
    photos = await ref.watch(photoStoreProvider.future);
  } catch (_) {
    photos = null;
  }
  final mirror = await ref.watch(powerSyncMirrorProvider.future);
  return LocalDataCleaner(
    database: database,
    photoStore: photos,
    clearMirror: mirror?.clearForSignOut,
  );
});
