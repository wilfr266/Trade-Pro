import 'dart:async';

import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'powersync_diagnostics.dart';

/// Jeton de la session Supabase courante (aucun secret serveur).
class SessionToken {
  const SessionToken({
    required this.accessToken,
    required this.userId,
    this.expiresAt,
  });

  final String accessToken;
  final String userId;
  final DateTime? expiresAt;
}

/// Source du jeton, remplaçable dans les tests.
abstract interface class PowerSyncAuthSource {
  SessionToken? currentToken();

  /// Demande un rafraîchissement de la session (échecs ignorés).
  Future<void> refresh();
}

class SupabasePowerSyncAuthSource implements PowerSyncAuthSource {
  const SupabasePowerSyncAuthSource(this._client);

  final SupabaseClient _client;

  @override
  SessionToken? currentToken() {
    final session = _client.auth.currentSession;
    if (session == null) return null;
    final expiresAt = session.expiresAt;
    return SessionToken(
      accessToken: session.accessToken,
      userId: session.user.id,
      expiresAt: expiresAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiresAt * 1000),
    );
  }

  @override
  Future<void> refresh() => _client.auth.refreshSession();
}

/// Connecteur du **miroir de lecture**.
///
/// - Authentification : le jeton JWT de la session Supabase de l'utilisateur
///   (validé par PowerSync via « Use Supabase Auth ») ; jamais de clé
///   `service_role`.
/// - Envoi : AUCUN. Les écritures métier passent exclusivement par la file
///   Drift et la RPC `apply_sync_operation`. L'application n'écrit jamais
///   dans les tables PowerSync ; une écriture locale y serait une erreur de
///   programmation. Elle est alors écartée (jamais envoyée au serveur, et
///   remplacée par la donnée serveur au point de contrôle suivant), comptée
///   et journalisée, pour ne pas bloquer le téléchargement.
class SupabasePowerSyncConnector extends PowerSyncBackendConnector {
  SupabasePowerSyncConnector({
    required this.endpoint,
    required this.auth,
    required this.diagnostics,
    this.refreshTimeout = const Duration(seconds: 5),
  });

  final String endpoint;
  final PowerSyncAuthSource auth;
  final PowerSyncDiagnostics diagnostics;
  final Duration refreshTimeout;
  Future<void>? _refreshing;

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async {
    await _refreshing;
    final token = auth.currentToken();
    if (token == null) return null;
    return PowerSyncCredentials(
      endpoint: endpoint,
      token: token.accessToken,
      userId: token.userId,
      expiresAt: token.expiresAt,
    );
  }

  @override
  void invalidateCredentials() {
    diagnostics.record('Jeton refusé : rafraîchissement de la session.');
    _refreshing = auth
        .refresh()
        .timeout(refreshTimeout)
        .then<void>((_) {}, onError: (Object _) {});
  }

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {
    final transaction = await database.getNextCrudTransaction();
    if (transaction == null) return;
    await discardUnexpectedWrites(
      transaction.crud.map((entry) => entry.table).toSet(),
      transaction.complete,
    );
  }

  /// Écarte des écritures locales inattendues sans rien envoyer.
  Future<void> discardUnexpectedWrites(
    Set<String> tables,
    Future<void> Function() complete,
  ) async {
    diagnostics.discardedLocalWrites++;
    diagnostics.record(
      'Écriture locale inattendue écartée (miroir en lecture seule) : '
      '${tables.join(', ')}.',
    );
    await complete();
  }
}
