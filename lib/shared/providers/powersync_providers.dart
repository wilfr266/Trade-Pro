import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart';

import '../../core/powersync/powersync_config.dart';
import '../../core/powersync/powersync_connector.dart';
import '../../core/powersync/powersync_diagnostics.dart';
import '../../core/powersync/powersync_mirror.dart';
import '../../core/powersync/powersync_schema.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../services/cache_pull_service.dart';
import 'database_provider.dart';
import 'session_provider.dart';

final powerSyncConfigProvider = Provider<PowerSyncConfig>(
  (ref) => PowerSyncConfig.fromEnvironment,
);

final powerSyncDiagnosticsProvider = Provider<PowerSyncDiagnostics>(
  (ref) => PowerSyncDiagnostics(),
);

/// Miroir de lecture PowerSync, `null` s'il est désactivé (pas de
/// POWERSYNC_URL) ou si Supabase n'est pas configuré. Une erreur d'ouverture
/// est journalisée et n'affecte pas le reste de l'application.
final powerSyncMirrorProvider = FutureProvider<PowerSyncMirror?>((ref) async {
  final config = ref.watch(powerSyncConfigProvider);
  final client = ref.watch(supabaseClientProvider);
  if (!config.isEnabled || client == null) return null;
  final diagnostics = ref.watch(powerSyncDiagnosticsProvider);
  try {
    final directory = await getApplicationSupportDirectory();
    final database = PowerSyncDatabase(
      schema: powerSyncSchema,
      // Fichier distinct de la base Drift : aucun partage de tables.
      path: path.join(directory.path, 'powersync_mirror.db'),
    );
    await database.initialize();
    final mirror = PowerSyncMirror(
      database: database,
      diagnostics: diagnostics,
      connectorFactory: () => SupabasePowerSyncConnector(
        endpoint: config.endpoint,
        auth: SupabasePowerSyncAuthSource(client),
        diagnostics: diagnostics,
      ),
    );
    ref.onDispose(() => unawaited(mirror.close()));
    ref.listen(sessionProvider, (previous, next) {
      unawaited(
        mirror.applySession(
          next.status == SessionStatus.signedIn ? next.ownerId : null,
        ),
      );
    }, fireImmediately: true);
    return mirror;
  } catch (error) {
    diagnostics.record(
      'Ouverture du miroir impossible : ${error.runtimeType}.',
    );
    return null;
  }
});

final powerSyncStatusProvider = StreamProvider<SyncStatus?>((ref) async* {
  final mirror = await ref.watch(powerSyncMirrorProvider.future);
  if (mirror == null) {
    yield null;
    return;
  }
  yield mirror.currentStatus;
  yield* mirror.statusStream;
});

/// Comparaison, table par table, du miroir PowerSync et du cache Drift.
class MirrorComparison {
  const MirrorComparison(this.table, this.mirrorRows, this.driftRows);

  final String table;
  final int mirrorRows;
  final int? driftRows;

  bool get matches => driftRows == null || driftRows == mirrorRows;
}

final mirrorComparisonProvider =
    FutureProvider.autoDispose<List<MirrorComparison>>((ref) async {
      final mirror = await ref.watch(powerSyncMirrorProvider.future);
      final ownerId = ref.watch(sessionProvider).ownerId;
      if (mirror == null || ownerId == null) return const [];
      final database = await ref.watch(appDatabaseProvider.future);
      final rows = await database
          .customSelect(
            'SELECT entity_type, count(*) AS n FROM entity_cache '
            'WHERE owner_id = ? AND is_deleted = 0 GROUP BY entity_type',
            variables: [Variable.withString(ownerId)],
          )
          .get();
      final drift = <String, int>{
        for (final row in rows)
          _tableOf(row.read<String>('entity_type')): row.read<int>('n'),
      };
      final mirrorCounts = await mirror.rowCounts();
      return [
        for (final MapEntry(key: table, value: count) in mirrorCounts.entries)
          MirrorComparison(
            table,
            count,
            // L'historique des commandes vient d'une vue côté Drift.
            drift[table == 'audit_logs' ? 'v_order_events' : table],
          ),
      ];
    });

String _tableOf(String entityKind) =>
    CacheEntityKind.values
        .where((kind) => kind.name == entityKind)
        .map((kind) => kind.tableName)
        .firstOrNull ??
    entityKind;
