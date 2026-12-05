import 'dart:async';
import 'dart:isolate';

import 'package:drift/drift.dart';

import '../../database/app_database.dart';
import '../data/shop_snapshot.dart';
import '../models/sync_operation.dart';
import '../sync/business_operations.dart';

/// Accès des écrans aux données de la boutique.
///
/// Lecture : vue projetée (cache serveur + opérations en attente).
/// Écriture : uniquement par la file Drift existante, jamais directement
/// dans les tables serveur ni dans le cache.
abstract interface class ShopRepository {
  Stream<ShopSnapshot> watch();

  /// Place l'opération dans la file locale et retourne son identifiant.
  Future<String> submit(PendingOperation operation);

  /// Nouvel essai d'une opération rejetée.
  Future<bool> retry(String operationId);

  /// Abandon explicite d'une opération rejetée ou en conflit.
  Future<bool> discard(String operationId);
}

class DriftShopRepository implements ShopRepository {
  DriftShopRepository({
    required this.database,
    required this.ownerId,
    this.onQueueChanged,
  });

  final AppDatabase database;
  final String ownerId;

  /// Appelé après chaque ajout en file (déclenche la synchronisation).
  final void Function()? onQueueChanged;

  /// Nombre de lignes en cache à partir duquel la vue est construite dans
  /// un isolat d'arrière-plan. En dessous, le lancement de l'isolat coûte
  /// plus qu'il ne rapporte.
  static const backgroundBuildThreshold = 3000;

  /// Lit le cache et la file, puis construit la vue. Avec un historique
  /// important, le décodage et la projection se font hors du fil de
  /// l'interface ; le résultat est identique dans les deux cas.
  Future<ShopSnapshot> load({bool? inBackground}) async {
    final logoPreference = await (database.select(
      database.appPreferences,
    )..where((row) => row.key.equals('shop_logo:$ownerId'))).getSingleOrNull();
    final raw = await database.entityCacheDao.rawPayloadsForOwner(ownerId);
    final operations = await database.syncQueueDao.operationsForOwner(ownerId);
    final passes = await database.entityCacheDao.passStartTimes(ownerId);
    final rows = raw.values.fold<int>(0, (sum, list) => sum + list.length);
    if (inBackground ?? rows >= backgroundBuildThreshold) {
      final snapshot = await Isolate.run(() => _build(raw, operations, passes));
      return snapshot.copyWithSettings(
        snapshot.settings.merge({'logo_url': logoPreference?.value}),
      );
    }
    final snapshot = _build(raw, operations, passes);
    return snapshot.copyWithSettings(
      snapshot.settings.merge({'logo_url': logoPreference?.value}),
    );
  }

  static ShopSnapshot _build(
    Map<String, List<String>> raw,
    List<SyncOperation> operations,
    Map<String, DateTime> passes,
  ) => ShopSnapshot.fromRawPayloads(
    raw: raw,
    operations: operations,
    passStartedAt: passes,
  );

  /// Reconstruit la vue à chaque modification du cache, de la file ou des
  /// marqueurs de rapatriement. Les rafales de modifications sont regroupées.
  @override
  Stream<ShopSnapshot> watch() {
    late final StreamController<ShopSnapshot> controller;
    StreamSubscription<Set<TableUpdate>>? subscription;
    var loading = false;
    var dirty = false;

    Future<void> refresh() async {
      if (loading) {
        dirty = true;
        return;
      }
      loading = true;
      try {
        do {
          dirty = false;
          final snapshot = await load();
          if (!controller.isClosed) controller.add(snapshot);
        } while (dirty && !controller.isClosed);
      } catch (error, stackTrace) {
        if (!controller.isClosed) controller.addError(error, stackTrace);
      } finally {
        loading = false;
      }
    }

    controller = StreamController<ShopSnapshot>(
      onListen: () {
        subscription = database
            .tableUpdates(
              TableUpdateQuery.onAllTables([
                database.entityCache,
                database.syncQueue,
                database.syncMetadata,
              ]),
            )
            .listen((_) => unawaited(refresh()));
        unawaited(refresh());
      },
      onCancel: () async {
        await subscription?.cancel();
        await controller.close();
      },
    );
    return controller.stream;
  }

  @override
  Future<String> submit(PendingOperation operation) async {
    final id = await database.syncQueueDao.enqueueOperation(ownerId, operation);
    onQueueChanged?.call();
    return id;
  }

  @override
  Future<bool> retry(String operationId) async {
    final done = await database.syncQueueDao.retryFailed(ownerId, operationId);
    if (done) onQueueChanged?.call();
    return done;
  }

  @override
  Future<bool> discard(String operationId) =>
      database.syncQueueDao.discard(ownerId, operationId);
}
