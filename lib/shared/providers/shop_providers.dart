import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../data/shop_snapshot.dart';
import '../repositories/shop_repository.dart';
import '../sync/business_operations.dart';
import 'database_provider.dart';
import 'session_provider.dart';
import 'synchronization_service_provider.dart';

final shopRepositoryProvider = FutureProvider<ShopRepository?>((ref) async {
  final session = ref.watch(sessionProvider);
  final ownerId = session.ownerId;
  // On ouvre le dépôt dès que l'identité est connue, que la session soit
  // complètement vérifiée (signedIn) ou encore en cours de restauration
  // (restoring). Cela permet d'afficher les données locales hors ligne
  // immédiatement, sans attendre la confirmation réseau.
  if ((session.status != SessionStatus.signedIn &&
          session.status != SessionStatus.restoring) ||
      ownerId == null) {
    return null;
  }
  final database = await ref.watch(appDatabaseProvider.future);
  return DriftShopRepository(
    database: database,
    ownerId: ownerId,
    onQueueChanged: () => unawaited(_requestSync(ref)),
  );
});

Future<void> _requestSync(Ref ref) async {
  final service = await ref.read(synchronizationServiceProvider.future);
  await service?.synchronizeAll();
}

/// Vue projetée de la boutique, mise à jour à chaque changement local.
final shopSnapshotProvider = StreamProvider<ShopSnapshot>((ref) async* {
  final repository = await ref.watch(shopRepositoryProvider.future);
  if (repository == null) {
    yield ShopSnapshot.empty;
    return;
  }
  yield* repository.watch();
});

/// Point d'écriture unique des écrans.
abstract interface class OperationGateway {
  Future<String> submit(PendingOperation operation);
  Future<bool> retry(String operationId);
  Future<bool> discard(String operationId);
}

class RepositoryOperationGateway implements OperationGateway {
  RepositoryOperationGateway(this._ref);

  final Ref _ref;

  Future<ShopRepository> _repository() async {
    final repository = await _ref.read(shopRepositoryProvider.future);
    if (repository == null) {
      throw StateError('Connexion requise pour enregistrer une opération.');
    }
    return repository;
  }

  @override
  Future<String> submit(PendingOperation operation) async =>
      (await _repository()).submit(operation);

  @override
  Future<bool> retry(String operationId) async =>
      (await _repository()).retry(operationId);

  @override
  Future<bool> discard(String operationId) async =>
      (await _repository()).discard(operationId);
}

final operationGatewayProvider = Provider<OperationGateway>(
  RepositoryOperationGateway.new,
);

/// URL signée d'une photo du bucket privé ; `null` hors ligne ou en erreur.
final productImageUrlProvider = FutureProvider.family<String?, String>((
  ref,
  path,
) async {
  final client = ref.watch(supabaseClientProvider);
  if (client == null) return null;
  try {
    return await client.storage
        .from('business-files')
        .createSignedUrl(path, 3600);
  } catch (_) {
    return null;
  }
});
