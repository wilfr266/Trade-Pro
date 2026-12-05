import 'dart:async';

import 'package:powersync/powersync.dart';

import 'powersync_diagnostics.dart';
import 'powersync_schema.dart';

/// Décision à prendre quand la session change.
enum MirrorAction {
  /// Rien à faire.
  none,

  /// Se connecter (même compte que les données du miroir, ou miroir vide).
  connect,

  /// Un autre compte se connecte : vider le miroir avant de se connecter,
  /// pour qu'aucune donnée du compte précédent ne reste lisible.
  clearThenConnect,

  /// Déconnexion : arrêter la synchronisation, conserver le miroir.
  disconnect,
}

MirrorAction decideMirrorAction({
  required String? sessionOwnerId,
  required String? mirrorOwnerId,
  required bool isConnected,
}) {
  if (sessionOwnerId == null) {
    return isConnected ? MirrorAction.disconnect : MirrorAction.none;
  }
  if (mirrorOwnerId != null && mirrorOwnerId != sessionOwnerId) {
    return MirrorAction.clearThenConnect;
  }
  return isConnected ? MirrorAction.none : MirrorAction.connect;
}

/// Miroir de lecture PowerSync : base SQLite séparée (`powersync_mirror.db`),
/// alimentée par les Sync Streams. Il n'est lu par aucun écran métier à ce
/// stade : il sert à valider la synchronisation descendante en parallèle de
/// Drift (comparaison dans l'écran Synchronisation).
class PowerSyncMirror {
  PowerSyncMirror({
    required this.database,
    required this.connectorFactory,
    required this.diagnostics,
  });

  final PowerSyncDatabase database;
  final PowerSyncBackendConnector Function() connectorFactory;
  final PowerSyncDiagnostics diagnostics;
  Future<void> _pending = Future.value();
  bool _connected = false;

  Stream<SyncStatus> get statusStream => database.statusStream;

  SyncStatus get currentStatus => database.currentStatus;

  /// Applique la session : connexion, changement de compte ou déconnexion.
  /// Les appels sont sérialisés pour éviter deux connexions concurrentes.
  Future<void> applySession(String? ownerId) {
    _pending = _pending.then((_) => _apply(ownerId)).catchError((Object error) {
      diagnostics.record('Erreur du miroir : ${error.runtimeType}.');
    });
    return _pending;
  }

  Future<void> _apply(String? ownerId) async {
    final action = decideMirrorAction(
      sessionOwnerId: ownerId,
      mirrorOwnerId: await _mirrorOwner(),
      isConnected: _connected,
    );
    switch (action) {
      case MirrorAction.none:
        return;
      case MirrorAction.disconnect:
        await database.disconnect();
        _connected = false;
        diagnostics.record('Déconnecté (miroir conservé pour ce compte).');
      case MirrorAction.clearThenConnect:
        await database.disconnectAndClear();
        _connected = false;
        diagnostics.record('Autre compte : miroir vidé.');
        await _connect(ownerId!);
      case MirrorAction.connect:
        await _connect(ownerId!);
    }
  }

  Future<void> _connect(String ownerId) async {
    await database.writeTransaction((tx) async {
      await tx.execute('DELETE FROM mirror_owner');
      await tx.execute(
        'INSERT INTO mirror_owner(id, owner_id) VALUES (uuid(), ?)',
        [ownerId],
      );
    });
    await database.connect(connector: connectorFactory());
    _connected = true;
    diagnostics.record('Connexion du miroir demandée.');
  }

  Future<String?> _mirrorOwner() async {
    final row = await database.getOptional(
      'SELECT owner_id FROM mirror_owner LIMIT 1',
    );
    return row?['owner_id'] as String?;
  }

  /// Nombre de lignes par table synchronisée.
  Future<Map<String, int>> rowCounts() async {
    final counts = <String, int>{};
    for (final table in powerSyncStreamTables.values.expand((t) => t)) {
      final row = await database.get('SELECT count(*) AS n FROM $table');
      counts[table] = row['n'] as int;
    }
    return counts;
  }

  /// Déconnexion volontaire : le miroir (relisible depuis le serveur) est
  /// vidé pour ne laisser aucune donnée du compte sur la tablette.
  Future<void> clearForSignOut() {
    _pending = _pending.then((_) async {
      await database.disconnectAndClear();
      _connected = false;
      diagnostics.record('Déconnexion volontaire : miroir vidé.');
    });
    return _pending;
  }

  Future<void> close() async {
    await _pending;
    await database.close();
  }
}
