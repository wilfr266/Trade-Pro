import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/sync_operation.dart';
import '../models/sync_status.dart';
import 'connectivity_service_provider.dart';
import 'session_provider.dart';
import 'shop_providers.dart';
import 'synchronization_service_provider.dart';

/// Présence d'une interface réseau (faux si le plugin est indisponible).
final networkStatusProvider = StreamProvider<bool>((ref) async* {
  final connectivity = ref.watch(connectivityServiceProvider);
  try {
    yield await connectivity.hasNetworkInterface();
    yield* connectivity.availabilityChanges;
  } catch (_) {
    yield false;
  }
});

final syncActivityProvider = StreamProvider<SyncActivity>((ref) async* {
  final service = await ref.watch(synchronizationServiceProvider.future);
  if (service == null) {
    yield const SyncActivity(isRunning: false);
    return;
  }
  yield service.currentActivity;
  yield* service.activityChanges;
});

final syncStatusProvider = Provider<SyncStatusView>((ref) {
  final sessionStatus = ref.watch(sessionProvider).status;
  if (sessionStatus != SessionStatus.signedIn &&
      sessionStatus != SessionStatus.restoring) {
    return const SyncStatusView(isConfigured: false);
  }
  final snapshot = ref.watch(shopSnapshotProvider).value;
  final activity = ref.watch(syncActivityProvider).value;
  return SyncStatusView(
    isOnline: ref.watch(networkStatusProvider).value ?? false,
    isRunning: activity?.isRunning ?? false,
    waitingCount: snapshot?.waitingOperationCount ?? 0,
    problemCount: snapshot?.problemOperations.length ?? 0,
    conflictCount:
        snapshot?.problemOperations
            .where((o) => o.status == SyncQueueStatus.conflict)
            .length ??
        0,
    lastRun: activity?.lastReport?.status,
  );
});
