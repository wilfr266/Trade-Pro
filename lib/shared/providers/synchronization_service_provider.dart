import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../../shared/repositories/entity_cache_repository.dart';
import '../../shared/services/cache_pull_service.dart';
import '../../shared/services/synchronization_service.dart';

import '../photos/photo_store.dart';
import '../photos/photo_upload_executor.dart';
import 'connectivity_service_provider.dart';
import 'database_provider.dart';
import 'photo_providers.dart';
import 'session_provider.dart';

export '../../shared/services/synchronization_service.dart';

final synchronizationServiceProvider = FutureProvider<SynchronizationService?>((
  ref,
) async {
  final client = ref.watch(supabaseClientProvider);
  if (client == null) return null;
  final session = ref.watch(sessionProvider);
  if (session.status != SessionStatus.signedIn &&
      session.status != SessionStatus.restoring) {
    return null;
  }
  final ownerId = session.ownerId;
  if (ownerId == null) return null;

  final database = await ref.watch(appDatabaseProvider.future);
  final photoStore = await ref.watch(photoStoreProvider.future);
  final cachePull = CachePullService(
    cacheRepository: DriftEntityCacheRepository(database.entityCacheDao),
    pullSource: SupabaseCachePullSource(client),
  );
  final service = SynchronizationService(
    ownerId,
    database.syncQueueDao,
    ref.watch(connectivityServiceProvider),
    // Les photos passent par la même file ; seule leur exécution diffère.
    PhotoUploadExecutor(
      SupabaseRpcSyncExecutor(client),
      photoStore,
      SupabasePhotoRemote(client),
    ),
    cachePull,
  );
  ref.onDispose(() => unawaited(service.dispose()));
  await service.start();
  return service;
});
